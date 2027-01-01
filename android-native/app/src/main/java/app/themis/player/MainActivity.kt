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
import android.os.Looper
import android.os.PowerManager
import android.os.Handler
import android.media.AudioManager
import androidx.media3.datasource.HttpDataSource
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.drawable.BitmapDrawable
import android.util.Base64
import java.io.ByteArrayOutputStream
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitTouchSlopOrCancellation
import androidx.compose.foundation.gestures.horizontalDrag
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.zIndex
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.foundation.pager.VerticalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.SwitchDefaults
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.foundation.Canvas
import androidx.compose.ui.draw.blur
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import java.io.File
import kotlin.math.sin
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.palette.graphics.Palette
import coil.request.ImageRequest
import coil.size.Size as CoilSize
import coil.transform.Transformation
import coil.ImageLoader
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import android.app.Activity
import androidx.activity.ComponentActivity
import androidx.browser.customtabs.CustomTabsIntent
import androidx.credentials.CredentialManager
import androidx.credentials.CustomCredential
import androidx.credentials.GetCredentialRequest
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.NoCredentialException
import com.google.android.libraries.identity.googleid.GetGoogleIdOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.SystemBarStyle
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.material3.Typography
import androidx.compose.material3.LocalTextStyle
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.foundation.border
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.material3.Shapes
import androidx.compose.ui.window.Dialog
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.IndicationNodeFactory
import androidx.compose.ui.node.DelegatableNode
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.interaction.FocusInteraction
import androidx.compose.foundation.interaction.InteractionSource
import androidx.compose.foundation.interaction.PressInteraction
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.ui.unit.Density
import androidx.compose.foundation.layout.ime
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.defaultMinSize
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
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalRippleConfiguration
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.RippleConfiguration
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.key
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.runtime.snapshotFlow
import androidx.core.app.ActivityCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.ui.PlayerView
import androidx.media3.ui.AspectRatioFrameLayout
import android.net.ConnectivityManager
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import coil.compose.AsyncImage
import coil.compose.rememberAsyncImagePainter
import androidx.compose.foundation.Image
import androidx.compose.ui.res.painterResource
import com.google.common.util.concurrent.MoreExecutors
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject

// Design tokens (0.5.25 parity, Claude+Kimi blend, Excel-approved).
// Android's own B/W design, halfway Spotify-like already: craft only,
// no green clone, no Material You dynamic colour.
// Glass/Classic Appearance (bundle185) lives in Appearance.kt.
// Black C surfaces, text #FFF/#AAA/#8A8A8A, weights 400/500/700 only,
// margin 16, rows 64 (Library cover 56 on a 74 pitch), chips 32/r8
// #242424 with white/black selected, Kubai icons 24/20/16 only.
private val Bg = Color(0xFF121212)
private val Card = Color(0xFF1A1A1A)
private val CardRaised = Color(0xFF242424)
private val Dock = Color(0xFF121212) // bundle186: tab bar = page black (Excel Dec27: pill/bar not black); was #1a1a1a + Glass lighten 0.18/alpha .88 = ~#3e3e3e grey lift
// Bundle185 docked tab bar (Excel Dec 26: tab + miniplayer to
// the bottom like Spotify spacing; tab no longer floats, the
// miniplayer still does, small gap like before). Full width
// on the bottom
// edge, navigation-bar inset padded INSIDE the bar so the
// Dock colour runs to the physical edge. Heights here are
// the single source for the content bottom pad in MainScreen.
private val TabBarHeight = 58.dp // hairline 1 + pads 4/4 + tab 49; + nav inset inside
private val MiniPlayerHeight = 63.dp // row 60 (48 controls + 6/6) + progress 3
private val MiniTabGap = 8.dp // miniplayer bottom to tab-bar top, as before
// Bundle197: miniplayer is a capsule (transparent tab pill,
// iOS parity), not the radius-10 cover-tinted card.
private val CapsuleShape = RoundedCornerShape(percent = 50)
private val Highlight = Color(0xFF242424)
private val TextPrimary = Color(0xFFFFFFFF)
private val TextSecondary = Color(0xFFAAAAAA)
private val TextTertiary = Color(0xFF8A8A8A)
/** ON fill for toggled controls. Never white (Excel 2026-12-16).
 *  0.5.13 readable toggle: mid-grey track (was #5C5C66, read as
 *  grey-on-grey) with a black knob on switches, white text on
 *  chips -- state reads at a glance, still pure B/W family. */
private val ToggleOn = Color(0xFF9A9A9A)
private val Hairline = Color.White.copy(alpha = 0.08f)
private val Dim = TextSecondary
private val Faint = TextTertiary

// Bundle185 Home density (Excel Dec 26: copy Spotify closer;
// tokens from themis-clean-cards-dec26 REPORT, pt read as dp).
// THEMIS identity kept: Figtree, B/W, page black #121212 (Bg),
// no Spotify green/font/logo/tabs. Shelf = margin 18, two full
// cards + third peeking ~46, gap 16: card = (width - 96) / 2,
// which is 159 on a 414dp phone and scales down on narrower
// phones instead of squeezing the peek away.
private val ShelfGrey = Color(0xFFA7A7A7)
private fun shelfCardDp(screenWidthDp: Int): Float =
    ((screenWidthDp - 96) / 2f).coerceAtLeast(120f)

/** Deep, readable tint from a cover colour: same hue, scaled so
 *  the brightest channel sits at 0.32 -- white text stays legible
 *  on any cover (feature card + miniplayer, bundle185). */
private fun deepTint(c: Color): Color {
    val m = maxOf(c.red, c.green, c.blue)
    if (m <= 0.001f) return Card
    val k = 0.32f / m
    return Color(c.red * k, c.green * k, c.blue * k)
}

/** Bundle185 card text stack, labels BELOW clean art only:
 *  type 13 grey, title 16/700 up to 2 lines, artists or
 *  description 13.5 grey up to 2 lines. No text on artwork. */
@Composable
fun CardTextStack(type: String?, title: String, sub: String?) {
    Spacer(Modifier.height(8.dp))
    if (!type.isNullOrBlank()) {
        Text(type, color = ShelfGrey, fontSize = 13.sp,
            lineHeight = 16.sp, maxLines = 1,
            overflow = TextOverflow.Ellipsis)
    }
    Text(title, color = Color.White, fontSize = 16.sp,
        lineHeight = 20.sp, fontWeight = FontWeight.Bold,
        maxLines = 2, overflow = TextOverflow.Ellipsis)
    if (!sub.isNullOrBlank()) {
        Text(sub, color = ShelfGrey, fontSize = 13.5.sp,
            lineHeight = 17.sp, maxLines = 2,
            overflow = TextOverflow.Ellipsis)
    }
}

// Legibility over light cover art (Discover full-bleed cards): white
// text carries a soft black shadow on top of the scrim gradient.
private val ArtTextShadow = Shadow(
    color = Color.Black.copy(alpha = 0.85f),
    offset = Offset(0f, 3f), blurRadius = 12f)
private val ArtTextStyle = TextStyle(shadow = ArtTextShadow)

// Figtree (OFL, FIGTREE-LICENSE.txt; Excel-approved 0.5.25) --
// Regular/Medium/Bold only, weights 400/500/700. The TTFs are not
// in git (binary push path); the downloadFigtreeFonts Gradle task
// fetches the sha256-pinned official Google Fonts files into
// res/font before resource processing. Inter files stay on disk,
// unreferenced, for one release as a rollback.
private val Figtree = FontFamily(
    Font(R.font.figtree_regular, FontWeight.Normal),
    Font(R.font.figtree_medium, FontWeight.Medium),
    Font(R.font.figtree_bold, FontWeight.Bold),
)
// Type roles (bundle182): every size the app actually uses has
// a role at the SAME size -- 15 title / 14 body / 13 secondary /
// 11 floor -- so routing call sites through roles changes no
// density. Raw fontSize outside display sizes is legacy; new
// text uses a role. 10sp and below do not exist (badge excepted).
private val ThemisType = Typography(
    displayLarge = TextStyle(fontFamily = Figtree, fontWeight = FontWeight.Bold, fontSize = 28.sp, lineHeight = 32.sp, letterSpacing = (-0.4).sp),
    displaySmall = TextStyle(fontFamily = Figtree, fontWeight = FontWeight.Bold, fontSize = 22.sp, lineHeight = 26.sp, letterSpacing = (-0.3).sp),
    headlineLarge = TextStyle(fontFamily = Figtree, fontWeight = FontWeight.Bold, fontSize = 32.sp, lineHeight = 36.sp, letterSpacing = (-0.5).sp),
    headlineMedium = TextStyle(fontFamily = Figtree, fontWeight = FontWeight.Bold, fontSize = 18.sp, lineHeight = 22.sp, letterSpacing = (-0.2).sp),
    headlineSmall = TextStyle(fontFamily = Figtree, fontWeight = FontWeight.Bold, fontSize = 20.sp, lineHeight = 24.sp),
    titleLarge = TextStyle(fontFamily = Figtree, fontWeight = FontWeight.Bold, fontSize = 18.sp, lineHeight = 22.sp, letterSpacing = (-0.2).sp),
    titleMedium = TextStyle(fontFamily = Figtree, fontWeight = FontWeight.Medium, fontSize = 15.sp, lineHeight = 19.sp),
    titleSmall = TextStyle(fontFamily = Figtree, fontWeight = FontWeight.Medium, fontSize = 13.sp, lineHeight = 17.sp),
    bodyLarge = TextStyle(fontFamily = Figtree, fontWeight = FontWeight.Normal, fontSize = 16.sp, lineHeight = 21.sp),
    bodyMedium = TextStyle(fontFamily = Figtree, fontWeight = FontWeight.Normal, fontSize = 14.sp, lineHeight = 19.sp),
    bodySmall = TextStyle(fontFamily = Figtree, fontWeight = FontWeight.Normal, fontSize = 13.sp, lineHeight = 17.sp),
    labelLarge = TextStyle(fontFamily = Figtree, fontWeight = FontWeight.Medium, fontSize = 14.sp, lineHeight = 17.sp),
    labelMedium = TextStyle(fontFamily = Figtree, fontWeight = FontWeight.Medium, fontSize = 12.sp, lineHeight = 15.sp),
    labelSmall = TextStyle(fontFamily = Figtree, fontWeight = FontWeight.Medium, fontSize = 11.sp, lineHeight = 14.sp),
)

/** Material 3 minimum touch target: 48dp hit area, visual size
 *  kept by drawing the disc/chip inside it (bundle182 audit).
 *  Apply BEFORE clickable on the outer box; the visual goes in
 *  an inner box so filled shapes do not grow. */
private fun Modifier.touch48(): Modifier =
    this.defaultMinSize(minWidth = 48.dp, minHeight = 48.dp)

/** TalkBack: one merged button node with a real label (and
 *  selected state for toggles/chips), instead of an unlabelled
 *  clickable wrapping a separately-focused icon. */
private fun Modifier.buttonSemantics(
    label: String, selected: Boolean? = null,
): Modifier = semantics(mergeDescendants = true) {
    role = Role.Button
    contentDescription = label
    if (selected != null) this.selected = selected
}

/** Wavy playing-bars loader. No spinners anywhere in THEMIS. */
@Composable
fun WavyLoader(modifier: Modifier = Modifier, color: Color = Color.White) {
    // Exact iOS WavyLoader (Loading.swift): 5 white capsules,
    // width 3, spacing 3, height 6 + 12 * wave where
    // wave = 0.5 + 0.5 * sin(t * 7 - i * 0.9), frame 31x18.
    var nowMs by remember { mutableLongStateOf(0L) }
    LaunchedEffect(Unit) {
        while (true) {
            withFrameMillis { nowMs = it }
        }
    }
    val t = nowMs / 1000.0
    Row(modifier.size(width = 31.dp, height = 18.dp),
        verticalAlignment = Alignment.CenterVertically,
        // iOS centres the 27pt bar group in the 31pt box; spacedBy
        // alone left-aligned it (2pt left clip look).
        horizontalArrangement = Arrangement.spacedBy(
            3.dp, Alignment.CenterHorizontally)) {
        for (i in 0 until 5) {
            val wave = 0.5 + 0.5 * sin(t * 7.0 - i * 0.9)
            Box(Modifier.width(3.dp)
                .height((6 + 12 * wave).dp)
                .clip(RoundedCornerShape(99.dp))
                .background(color))
        }
    }
}


/** Web OAuth client ID (public; also the ID-token audience the server
 *  verifies). Native sign-in additionally needs an Android OAuth client
 *  for app.themis.player + the signing SHA-1 in the same Google Cloud
 *  project — see docs/google-signin.md. */
const val GOOGLE_WEB_CLIENT_ID =
    "595622868507-4at9n7ff1e8oiofa6n58e195aeqdqub4.apps.googleusercontent.com"

/** Fallback only (no Google account / Credential Manager unavailable):
 *  a REAL Custom Tab via androidx.browser — stays in THEMIS' task with
 *  a black toolbar. The old raw-extras ACTION_VIEW had a null session
 *  binder, so Android treated it as a plain VIEW: Chrome opened, then
 *  the Google app intercepted accounts.google.com. Never plain VIEW. */
fun openInAppBrowser(ctx: Context, url: String) {
    val intent = CustomTabsIntent.Builder()
        .setToolbarColor(android.graphics.Color.BLACK)
        .setSecondaryToolbarColor(android.graphics.Color.BLACK)
        .setShowTitle(true)
        .setShareState(CustomTabsIntent.SHARE_STATE_OFF)
        .build()
    // Pin to a Custom-Tab-capable browser so no other app (Google app)
    // can intercept the auth redirect chain.
    val pm = ctx.packageManager
    val probe = Intent(Intent.ACTION_VIEW, Uri.parse(url))
    val provider = pm.queryIntentActivities(probe, PackageManager.MATCH_ALL)
        .firstOrNull { info ->
            val svc = Intent("android.support.customtabs.action.CustomTabsService")
                .setPackage(info.activityInfo.packageName)
            pm.resolveService(svc, 0) != null
        }?.activityInfo?.packageName
    if (provider != null) intent.intent.setPackage(provider)
    intent.launchUrl(ctx, Uri.parse(url))
}

/** Native Google sign-in: Credential Manager account sheet inside
 *  THEMIS — no browser, no Chrome, no Google app. Returns the Google
 *  ID token for the server to verify. Throws on cancel/no-account so
 *  the caller can fall back to the Custom Tab web flow. */
suspend fun googleIdToken(ctx: Context): String {
    val option = GetGoogleIdOption.Builder()
        .setFilterByAuthorizedAccounts(false)
        .setServerClientId(GOOGLE_WEB_CLIENT_ID)
        .setAutoSelectEnabled(false)
        .build()
    val request = GetCredentialRequest.Builder()
        .addCredentialOption(option)
        .build()
    val activity = ctx as? Activity
        ?: throw IllegalStateException("Google sign-in needs an activity")
    val result = CredentialManager.create(ctx).getCredential(activity, request)
    val cred = result.credential
    if (cred is CustomCredential &&
        cred.type == GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL) {
        return GoogleIdTokenCredential.createFrom(cred.data).idToken
    }
    throw IllegalStateException("Unexpected credential type")
}

/** Honest Discover reason: "Because you play X" only when X is in the
 *  user's own artists (likes/follows/picks). Anything else gets an
 *  honest explore/country line, never a fake play history. */
fun honestReason(t: Track, ownArtists: Set<String>): String {
    val own = ownArtists.map { it.lowercase() }.toSet()
    // One human server reason or none: internal pipeline labels
    // (gated/fallback/model/confidence/match %/lane/BPM/key jargon)
    // are never shown, including reasons saved by older builds.
    val internalBits = listOf("gated", "fallback", "catalogue pick",
        "genre unverified", "own model", "key compatible", "bpm close",
        "you skip this artist", "% match", "more like this")
    val r = t.reason.orEmpty().split("\u2022").map { it.trim() }
        .firstOrNull { bit ->
            val low = bit.lowercase()
            bit.isNotBlank() && internalBits.none { low.contains(it) } &&
                !((low.startsWith("same ") || low.startsWith("close ") ||
                    low.startsWith("in the ")) && low.endsWith(" lane"))
        }.orEmpty()
    val claimsPlay = Regex("(?i)because you (play|played|listen|liked)").containsMatchIn(r)
    // Only a server reason is shown as a reason, and a personal
    // claim ("because you play/liked X") only when X is verifiably
    // in the user's own artists. No match % is ever shown.
    return if (r.isNotBlank() && (!claimsPlay ||
            t.displayArtist.lowercase() in own ||
            own.any { it.isNotBlank() && r.lowercase().contains(it) }))
        r.replace(Regex("(?i)\\s*[-\u2013\u2014]\\s*(topic|vevo)\\b"), "")
    else "Explore ${t.displayArtist}"
}

/** One song identity for dedupe/session habits: title+artist,
 *  letters/digits only (same rule as iOS). */
fun songKeyOf(t: Track): String =
    "${t.title} ${t.displayArtist}".lowercase().filter { it.isLetterOrDigit() }

/** 12 recent-7d / 13 fatigue: local play timestamps in prefs
 *  (song key + "artist:<name>" -> epoch seconds), pruned to 7d. */
fun loadRecent7d(ctx: android.content.Context): MutableMap<String, MutableList<Double>> {
    val raw = ctx.getSharedPreferences("themis", android.content.Context.MODE_PRIVATE)
        .getString("recent7d.v1", null) ?: return mutableMapOf()
    val cutoff = System.currentTimeMillis() / 1000.0 - 7 * 24 * 3600
    val out = mutableMapOf<String, MutableList<Double>>()
    runCatching {
        val o = org.json.JSONObject(raw)
        o.keys().forEach { k ->
            val arr = o.optJSONArray(k)
            val list = mutableListOf<Double>()
            if (arr != null) for (i in 0 until arr.length()) {
                val v = arr.optDouble(i)
                if (v >= cutoff) list += v
            }
            if (list.isNotEmpty()) out[k] = list
        }
    }
    return out
}

/** Artist spacing for shuffled / recommended / artist-radio
 *  queues (0.5.45): the same artist waits at least [minGap]
 *  other songs before playing again, so no back-to-back artist
 *  runs. Stable greedy reorder: relative order is kept except
 *  a too-soon repeat is deferred behind later artists.
 *  [seedArtists] are the artists just before this list (current
 *  track / queue tail), oldest first. When every remaining song
 *  breaks the gap (e.g. a single-artist queue) the song whose
 *  artist played longest ago goes next -- spacing relaxes only
 *  where it is impossible. Explicit album/playlist order never
 *  passes through here: playQueue itself is untouched. */
fun spaceArtists(tracks: List<Track>,
                 seedArtists: List<String> = emptyList(),
                 minGap: Int = 3): List<Track> {
    if (tracks.size <= 1 || minGap <= 0) return tracks
    val remaining = tracks.toMutableList()
    val placed = mutableListOf<String>()
    placed += seedArtists.map { it.lowercase() }
    val out = mutableListOf<Track>()
    while (remaining.isNotEmpty()) {
        val recent = placed.takeLast(minGap).toSet()
        var pick = remaining.indexOfFirst {
            it.displayArtist.lowercase() !in recent }
        if (pick < 0) {
            // Unavoidable repeat: longest-ago artist first.
            pick = remaining.indices.maxByOrNull { i ->
                val a = remaining[i].displayArtist.lowercase()
                val last = placed.lastIndexOf(a)
                if (last < 0) Int.MAX_VALUE else placed.size - last
            } ?: 0
        }
        val next = remaining.removeAt(pick)
        out += next
        placed += next.displayArtist.lowercase()
    }
    return out
}

fun recordRecent7d(ctx: android.content.Context, t: Track) {
    val store = loadRecent7d(ctx)
    val now = System.currentTimeMillis() / 1000.0
    store.getOrPut(songKeyOf(t)) { mutableListOf() } += now
    store.getOrPut("artist:${t.displayArtist.lowercase()}") { mutableListOf() } += now
    val bounded = if (store.size > 400)
        store.entries.sortedByDescending { it.value.maxOrNull() ?: 0.0 }
            .take(400).associate { it.key to it.value }
    else store
    val o = org.json.JSONObject()
    bounded.forEach { (k, v) -> o.put(k, org.json.JSONArray(v)) }
    ctx.getSharedPreferences("themis", android.content.Context.MODE_PRIVATE)
        .edit().putString("recent7d.v1", o.toString()).apply()
}

/** Cold-start guard: a personal-claim shelf (essentials/radio/because
 *  you/your top) whose dominant artist the user never played, liked,
 *  followed or picked is server leak from another profile — drop it.
 *  Country/diverse/explore shelves pass untouched. */
fun honestShelves(shelves: List<Shelf>, ownArtists: Set<String>): List<Shelf> {
    val own = ownArtists.map { it.lowercase() }.toSet()
    val personal = Regex("(?i)essentials|radio|because you|your top|made for you|based on|for fans of")
    return shelves.filter { shelf ->
        if (!personal.containsMatchIn(shelf.title)) return@filter true
        val artists = shelf.items.map { it.displayArtist.lowercase() }
        if (artists.isEmpty()) return@filter false
        val dominant = artists.groupingBy { it }.eachCount().maxByOrNull { it.value }!!.key
        dominant in own || shelf.artist?.lowercase() in own ||
            own.any { shelf.title.lowercase().contains(it) }
    }
}

/**
 * Crop-fill that removes baked-in letterbox/pillarbox bars
 * (0.5.13). Some sleeves arrive as a square image whose actual
 * picture is a landscape band between uniform grey/black bars;
 * ContentScale.Crop alone keeps those bars. This trims uniform
 * edge rows/columns (sampled luminance range <= 14) up to 42%
 * per side, then Crop fills the square with the real picture.
 * True square art has varied edges and passes through untouched
 * (trim under 2% on every side = no crop at all).
 */
private object TrimBarsTransformation : Transformation {
    override val cacheKey: String = "themis-trim-bars-v1"
    override suspend fun transform(input: Bitmap, size: CoilSize): Bitmap {
        val w = input.width; val h = input.height
        if (w < 32 || h < 32) return input
        fun lum(px: Int) = (0.299f * android.graphics.Color.red(px) +
            0.587f * android.graphics.Color.green(px) +
            0.114f * android.graphics.Color.blue(px))
        fun rowUniform(y: Int): Boolean {
            var lo = 255f; var hi = 0f
            var x = 0
            while (x < w) {
                val l = lum(input.getPixel(x, y))
                if (l < lo) lo = l; if (l > hi) hi = l
                if (hi - lo > 14f) return false
                x += maxOf(1, w / 48)
            }
            return true
        }
        fun colUniform(x: Int): Boolean {
            var lo = 255f; var hi = 0f
            var y = 0
            while (y < h) {
                val l = lum(input.getPixel(x, y))
                if (l < lo) lo = l; if (l > hi) hi = l
                if (hi - lo > 14f) return false
                y += maxOf(1, h / 48)
            }
            return true
        }
        var top = 0; while (top < h * 42 / 100 && rowUniform(top)) top++
        var bottom = h - 1
        while (bottom > h - h * 42 / 100 && rowUniform(bottom)) bottom--
        var left = 0; while (left < w * 42 / 100 && colUniform(left)) left++
        var right = w - 1
        while (right > w - w * 42 / 100 && colUniform(right)) right--
        val cw = right - left + 1; val ch = bottom - top + 1
        if (cw < w / 4 || ch < h / 4) return input
        if (left < w / 50 && top < h / 50 &&
            right > w - w / 50 && bottom > h - h / 50) return input
        return Bitmap.createBitmap(input, left, top, cw, ch)
    }
}

/** System reduced-motion: animator scale 0 = instant swaps. */
@Composable
private fun rememberReducedMotion(): Boolean {
    val ctx = LocalContext.current
    return remember {
        runCatching {
            android.provider.Settings.Global.getFloat(
                ctx.contentResolver,
                android.provider.Settings.Global.ANIMATOR_DURATION_SCALE,
                1f,
            ) == 0f
        }.getOrDefault(false)
    }
}

/**
 * Play/pause + favourite morph (spec 2026-12-22, 420ms):
 * dip to 0.82x by 90ms, glyph swaps at the dip (~180ms),
 * swell (heart 1.5x, play 1.14x) by 280ms, spring settle to
 * 1.0 by ~420ms. Un-liking dips and settles without the swell.
 * Fast repeat taps cancel to the latest state (the effect
 * restarts; nothing queues). Reduced motion = instant swap.
 * Shrink + existing press haptic only; no glow (Excel rule).
 */
@Composable
fun MorphGlyph(active: Boolean, swell: Float,
               iconFor: (Boolean) -> ImageVector,
               desc: String?, tint: Color, sizeDp: Int) {
    val reduced = rememberReducedMotion()
    var shown by remember { mutableStateOf(active) }
    val scale = remember { Animatable(1f) }
    var first by remember { mutableStateOf(true) }
    LaunchedEffect(active, reduced) {
        if (first) { first = false; shown = active; return@LaunchedEffect }
        if (reduced) { shown = active; scale.snapTo(1f); return@LaunchedEffect }
        // Dip, swap at the bottom, swell, settle. animateTo is
        // cancellable: a repeat tap restarts from current scale
        // toward the latest state.
        scale.animateTo(0.82f, tween(90))
        delay(90)
        shown = active
        scale.animateTo(if (active) swell else 1.06f, tween(100))
        scale.animateTo(1f, spring(dampingRatio = 0.62f, stiffness = 420f))
    }
    Icon(iconFor(shown), desc, tint = tint,
        modifier = Modifier.size(sizeDp.dp).graphicsLayer {
            scaleX = scale.value; scaleY = scale.value
        }.testTag("morph_glyph"))
}

/** Decode bucket for a measured cover box: smallest bucket
 *  that covers it, capped at 1280. Unmeasured (<=0) = 384
 *  placeholder bucket, but no request is emitted then. */
internal fun coverBucketPx(measuredPx: Int): Int = when {
    measuredPx <= 0 -> 384
    measuredPx <= 128 -> 128
    measuredPx <= 256 -> 256
    measuredPx <= 384 -> 384
    measuredPx <= 512 -> 512
    measuredPx <= 768 -> 768
    measuredPx <= 1024 -> 1024
    else -> 1280
}

/** Cover with Coil crossfade, hairline separation, one radius system. */
fun cleanTitle(t: String) = t.replace(Regex("\\s*\\([^)]*(official|video|audio|lyric)[^)]*\\)", RegexOption.IGNORE_CASE), "").trim().ifBlank { t }

@Composable
fun Cover(url: String?, modifier: Modifier = Modifier, radius: Int = 8,
          desc: String? = null, shadowDp: Int = 0,
          // iOS covers carry no hairline border (bare art).
          border: Boolean = false,
          fallbacks: List<String?> = emptyList(),
          trimBars: Boolean = false,
          // Android205 player A: hero passes Fit (whole cover,
          // no crop) + the cached 240 row cover as placeholder
          // so hi-res upgrades progressively over it instead of
          // a blank stage (iOS cached-240-wins race equivalent:
          // Android fallbacks only fire onError, but the hero
          // asked 720 = 640 server / 720 external, upscaled
          // ~1.3x on a 312dp+ stage at density 2.6-3).
          contentScale: ContentScale = ContentScale.Crop,
          placeholderUrl: String? = null,
          onExhausted: (() -> Unit)? = null) {
    val ctx = LocalContext.current
    // Empty-cover fallback: if the server /artwork request fails or
    // times out in a bulk Home load, retry once from Google's CDN
    // frame for the same video instead of staying a blank card.
    // Candidates in order: primary, caller fallbacks (other tracks by
    // the same artist), then the CDN frame. One dead/flat thumbnail
    // left top-artist circles blank.
    val candidates = remember(url, fallbacks) {
        (listOf(url) + fallbacks).filterNotNull().filter { it.isNotBlank() }.distinct()
    }
    var attempt by remember(url, fallbacks) { mutableIntStateOf(0) }
    val fallback = remember(url) {
        url?.let { Regex("video_id=([A-Za-z0-9_-]{6,64})").find(it)?.groupValues?.get(1) }
            // Bundle186: no ytimg fallback (Vevo frame); official
            // cover via /artwork, cache-busted.
            ?.let { "$BASE/artwork?video_id=$it&size=480&v=vevo1" }
    }
    val effective = candidates.getOrNull(attempt)
        ?: if (attempt > candidates.size) null else fallback
    // 0.5.56 optimization: decode capped to the laid-out
    // size (bucketed), never 1024/1280 art into a 44dp row.
    // Lane C: no request at all until first layout measures
    // the box (onSizeChanged fires before first draw), so a
    // row never pays a throwaway 384px decode and then a
    // second exact-bucket request. Crossfade only on large
    // art; animating every list row is pure GPU churn.
    var measuredPx by remember(url) { mutableIntStateOf(0) }
    val bucketPx = coverBucketPx(measuredPx)
    val req = remember(effective, trimBars, bucketPx, measuredPx) {
        ImageRequest.Builder(ctx)
            .data(if (measuredPx > 0) effective else null)
            .crossfade(if (bucketPx >= 512) 200 else 0)
            .size(bucketPx)
            .apply { if (trimBars) transformations(TrimBarsTransformation) }
            .build()
    }
    // 0.5.56: fallback prefetch removed -- warming 3 extra
    // covers per row cost more than the rare dead-primary
    // swap it saved; onError still walks candidates.
    // Placeholder capped to the same bucket (was uncapped:
    // a 240 hero placeholder decoded at source size).
    // Unconditional (slot-stable): null model = empty painter.
    val placeholderReq = remember(placeholderUrl, bucketPx, measuredPx) {
        ImageRequest.Builder(ctx)
            .data(if (measuredPx > 0) placeholderUrl else null)
            .size(bucketPx)
            .build()
    }
    val placeholderPainter = rememberAsyncImagePainter(placeholderReq)
    val shape = RoundedCornerShape(radius.dp)
    Box(modifier
        .onSizeChanged {
            val px = maxOf(it.width, it.height)
            if (px > 0 && px != measuredPx) measuredPx = px
        }
        .then(if (shadowDp > 0) Modifier.shadow(shadowDp.dp, shape) else Modifier)
        .clip(shape).background(CardRaised)
        .then(if (border) Modifier.border(1.dp, Hairline, shape)
              else Modifier), Alignment.Center) {
        // Letter tile only after all candidates exhausted (0.5.20
        // art-speed): during load show plain raised surface, no
        // letter flash while cover is on its way.
        if (attempt > candidates.size + 1) {
            Text(desc?.trim()?.firstOrNull { it.isLetterOrDigit() }
                    ?.uppercase() ?: "T",
                color = Dim, fontWeight = FontWeight.Bold, fontSize = 18.sp)
        }
        AsyncImage(req, desc, Modifier.fillMaxSize(),
            contentScale = contentScale,
            placeholder = placeholderPainter,
            onError = {
                attempt++
                // All candidates + CDN frame dead: tell the caller so
                // playlist/smart covers can show the generated look
                // instead of a blank dark card with a letter.
                if (attempt > candidates.size + 1) onExhausted?.invoke()
            })
    }
}

/** Palette ambient colour from a cover, desaturated toward grey so the
 *  B/W identity survives. Fallback is raised charcoal. */
@Composable
fun rememberCoverColor(url: String?): Color {
    val ctx = LocalContext.current
    var target by remember(url) { mutableStateOf(CardRaised) }
    LaunchedEffect(url) {
        if (url.isNullOrBlank()) return@LaunchedEffect
        withContext(Dispatchers.Default) {
            runCatching {
                // Shared Coil loader (was a new ImageLoader
                // per cover-colour call: own caches/threads).
                val loader = coil.Coil.imageLoader(ctx)
                val res = loader.execute(
                    ImageRequest.Builder(ctx).data(url)
                        .allowHardware(false).size(128).build())
                val bmp = (res.drawable as? BitmapDrawable)?.bitmap
                if (bmp != null) {
                    val pal = Palette.from(bmp).generate()
                    val rgb = pal.darkMutedSwatch?.rgb ?: pal.mutedSwatch?.rgb
                        ?: pal.dominantSwatch?.rgb
                    if (rgb != null) {
                        val c = Color(rgb)
                        val grey = (c.red + c.green + c.blue) / 3f
                        target = Color(
                            grey + (c.red - grey) * 0.45f,
                            grey + (c.green - grey) * 0.45f,
                            grey + (c.blue - grey) * 0.45f)
                    }
                }
            }
        }
    }
    val animated by animateColorAsState(target, tween(600), label = "coverColor")
    return animated
}


// ---------------------------------------------------------------- playlist covers
//
// Generated playlist / smart / mood covers (Android solid design, no
// Material You, no glass). Five styles mixed across playlists —
// diagonal, hero-blur, film-strip, waveform, mosaic (never stacked) —
// picked deterministically from a stable hash of the playlist id +
// name, so the same playlist always keeps its style, stock colour
// pair and pattern (waves / stripes / dots / halftone / grid /
// checker) on every launch and every phone. An uploaded cover photo
// wins outright; a preset chosen on iOS keeps its colours; track art
// fills the art-based styles where available, stock colour fills
// the rest.

enum class CoverStyle { DIAGONAL, HERO_BLUR, FILM_STRIP, WAVEFORM, MOSAIC }
enum class CoverPattern { WAVES, STRIPES, DOTS, HALFTONE, GRID, CHECKER }

data class CoverLook(
    val style: CoverStyle, val pattern: CoverPattern,
    val a: Color, val b: Color, val seedHash: Int,
)

/** Stock colour pairs, mockup first: sand/terracotta, mint/teal,
 *  indigo/navy, pink/burgundy, yellow/ember, green/orange. */
private val CoverPairs = listOf(
    Color(0xFFF2C078) to Color(0xFFB85C38),
    Color(0xFF3FE0B0) to Color(0xFF14505C),
    Color(0xFF5B5BF0) to Color(0xFF14143C),
    Color(0xFFFF5C8A) to Color(0xFF57122E),
    Color(0xFFFFC81E) to Color(0xFFC23A12),
    Color(0xFF3ED957) to Color(0xFFE07B12),
    Color(0xFF7A5CFF) to Color(0xFF241447),
    Color(0xFF38B6E8) to Color(0xFF0E3A5C),
    Color(0xFFFF7A45) to Color(0xFF6E1E3C),
    Color(0xFFB8E62E) to Color(0xFF2E5C14),
    Color(0xFFF5F0E6) to Color(0xFF2B2B30),
    Color(0xFFE84A6F) to Color(0xFF3C1024),
)

/** iOS built-in presets keep their colours inside the new styles. */
private val CoverPresetPairs = mapOf(
    "sunset" to (Color(0xFFFA8F4F) to Color(0xFFA3336B)),
    "ocean" to (Color(0xFF2685A8) to Color(0xFF0D244D)),
    "bloom" to (Color(0xFFD970AD) to Color(0xFF5C297A)),
    "ember" to (Color(0xFFC23829) to Color(0xFF29171A)),
    "midnight" to (Color(0xFF333D61) to Color(0xFF0A0D1A)),
    "citrus" to (Color(0xFFE0C738) to Color(0xFF386B2E)),
    "candy" to (Color(0xFF6BA1F5) to Color(0xFFBF6BDE)),
    "mono" to (Color(0xFFF5F5F5) to Color(0xFF2B2B30)),
)

/** FNV-1a: stable across launches/phones, unlike identity hashes. */
fun stableCoverHash(seed: String): Int {
    var h = 0x811C9DC5.toInt() // FNV offset basis
    for (c in seed) {
        h = h xor c.code
        h *= 16777619
    }
    return h and Int.MAX_VALUE
}

fun coverLookFor(seed: String, preset: String? = null): CoverLook {
    val h = stableCoverHash(seed)
    val styles = CoverStyle.values()
    val patterns = CoverPattern.values()
    val pair = CoverPresetPairs[preset?.lowercase()]
        ?: CoverPairs[(h / (styles.size * patterns.size)) % CoverPairs.size]
    return CoverLook(
        style = styles[h % styles.size],
        pattern = patterns[(h / styles.size) % patterns.size],
        a = pair.first, b = pair.second, seedHash = h,
    )
}

/** Locally saved cover photo (upload fallback / cache), per playlist. */
fun localCoverFile(ctx: Context, playlistId: String): File =
    File(File(ctx.filesDir, "playlist-covers"), "$playlistId.jpg")

fun DrawScope.drawCoverPattern(pattern: CoverPattern, color: Color) {
    val w = size.width; val h = size.height
    if (w <= 0f || h <= 0f) return
    when (pattern) {
        CoverPattern.WAVES -> {
            val rows = 6
            for (r in 0..rows) {
                val base = h * r / rows
                val path = Path()
                var x = 0f
                while (x <= w) {
                    val y = base + sin(x / w * 9.42f + r * 0.9f) * h * 0.028f
                    if (x == 0f) path.moveTo(x, y) else path.lineTo(x, y)
                    x += w / 24f
                }
                drawPath(path, color, style = Stroke(width = maxOf(2f, w * 0.012f)))
            }
        }
        CoverPattern.STRIPES -> {
            val step = w / 9f
            var x = -h
            while (x < w + h) {
                drawLine(color, Offset(x, h), Offset(x + h * 0.62f, 0f),
                    strokeWidth = maxOf(2f, w * 0.02f))
                x += step
            }
        }
        CoverPattern.DOTS, CoverPattern.HALFTONE -> {
            val cols = 7; val rows = 7
            for (cx in 0 until cols) for (cy in 0 until rows) {
                val radius = if (pattern == CoverPattern.DOTS) w * 0.024f
                    else w * (0.008f + 0.038f * (cx + cy).toFloat() / (cols + rows - 2))
                drawCircle(color, radius,
                    Offset(w * (cx + 0.5f) / cols, h * (cy + 0.5f) / rows))
            }
        }
        CoverPattern.GRID -> {
            val step = w / 7f
            var x = step
            while (x < w) {
                drawLine(color, Offset(x, 0f), Offset(x, h),
                    strokeWidth = maxOf(1.5f, w * 0.008f)); x += step
            }
            var y = h / 7f
            while (y < h) {
                drawLine(color, Offset(0f, y), Offset(w, y),
                    strokeWidth = maxOf(1.5f, w * 0.008f)); y += h / 7f
            }
        }
        CoverPattern.CHECKER -> {
            val cols = 6; val rows = 6
            val cw = w / cols; val ch = h / rows
            for (cx in 0 until cols) for (cy in 0 until rows) {
                if ((cx + cy) % 2 == 0)
                    drawRect(color, Offset(cx * cw, cy * ch), Size(cw, ch))
            }
        }
    }
}

@Composable
private fun CoverPatternOverlay(pattern: CoverPattern, alpha: Float) {
    Canvas(Modifier.fillMaxSize()) {
        drawCoverPattern(pattern, Color.White.copy(alpha = alpha))
    }
}

/** White solid play disc overlapping a cover's bottom-right corner. */
@Composable
fun CoverPlayButton(name: String, size: Int = 40, tag: String? = null,
                    onPlay: () -> Unit) {
    Box(
        Modifier.touch48().buttonSemantics("Play $name")
            .clickable { onPlay() }
            .then(if (tag != null) Modifier.testTag(tag) else Modifier),
        Alignment.Center,
    ) {
        Box(
            Modifier.size(size.dp).shadow(6.dp, CircleShape)
                .clip(CircleShape).background(Color.White),
            Alignment.Center,
        ) {
            Icon(KubaiIcons.Play, null, tint = Color.Black,
                modifier = Modifier.size((size * 0.55f).dp))
        }
    }
}

/**
 * One cover. [seed] is "playlist:{id}:{name}" /
 * "smart:{key}:{name}" / "mood:{key}" — style, colours and pattern
 * derive from it alone. Excel's rule (2026-12-19): generated
 * patterns ONLY when there is no image set. An uploaded/local photo
 * shows plain full; else real track art ([artUrls], best first)
 * shows plain full-bleed, untouched — no diagonal clip, hero-blur
 * inset, film-strip, waveform bars or mosaic tiles over it, and a
 * preset never restyles real art. The generated styles below are
 * the no-image case only (empty/artless playlist, mood pre-fetch).
 */
@Composable
fun PlaylistCover(
    seed: String, name: String, modifier: Modifier = Modifier,
    radius: Int = 16, customCover: String? = null, preset: String? = null,
    artUrls: List<String?> = emptyList(), forcedLook: CoverLook? = null,
    onPlay: (() -> Unit)? = null, playSize: Int = 40,
    playTag: String? = null, loading: Boolean = false,
    coverVersion: Int = 0,
) {
    val ctx = LocalContext.current
    val rememberedLook = remember(seed, preset) { coverLookFor(seed, preset) }
    val look = forcedLook ?: rememberedLook
    val local = remember(seed, customCover, coverVersion) {
        val id = seed.removePrefix("playlist:").substringBefore(":")
        if (seed.startsWith("playlist:") && customCover.isNullOrBlank()) {
            val f = localCoverFile(ctx, id)
            if (f.exists() && f.length() > 0) "file://${f.absolutePath}?v=${f.lastModified()}"
            else null
        } else null
    }
    val rawArts = artUrls.filterNotNull().filter { it.isNotBlank() }.distinct()
    // Broken/blank/dark-placeholder cover URL must never render a
    // blank dark card: on load failure fall back to the generated
    // look (style/pattern/colours from seed), generally for every
    // playlist/smart/mood cover.
    var artFailed by remember(seed, rawArts) { mutableStateOf(false) }
    var photoFailed by remember(seed, customCover) { mutableStateOf(false) }
    // Bundle190 gradient A: known smart/manual covers
    // (Liked/Rediscover/On Repeat/Made for you/Blend/Circle)
    // always render Mesh Bloom, never a slope/manual tile or
    // a server cover. User playlists keep custom/track art;
    // artless ones fall to their seeded gradient below.
    val gradientKey = GradientCovers.keyFor(seed, name)
    val smartGradient = seed.startsWith("smart:") &&
        gradientKey != null
    val arts = if (artFailed || smartGradient) emptyList()
        else rawArts
    val shape = RoundedCornerShape(radius.dp)
    Box(modifier.clip(shape).background(look.b)) {
        val photo = (customCover?.takeIf { it.isNotBlank() } ?: local)
            ?.takeIf { !photoFailed }
        if (photo != null) {
            Box(Modifier.fillMaxSize().testTag("cover_art")) {
                Cover(photo, Modifier.fillMaxSize(), radius = radius,
                    desc = name, onExhausted = { photoFailed = true })
            }
        } else if (arts.isNotEmpty()) {
            // Real art, full and untouched.
            Box(Modifier.fillMaxSize().testTag("cover_art")) {
                Cover(arts[0], Modifier.fillMaxSize(), radius = radius,
                    desc = name, fallbacks = arts.drop(1),
                    onExhausted = { artFailed = true })
            }
        } else Box(Modifier.fillMaxSize().testTag("cover_generated")) {
            GradientCover(coverKey = gradientKey, seed = seed,
                modifier = Modifier.fillMaxSize())
        }
        if (loading) {
            Box(Modifier.fillMaxSize()
                .background(Color.Black.copy(alpha = 0.55f)), Alignment.Center) {
                WavyLoader()
            }
        }
        if (onPlay != null) {
            Box(Modifier.align(Alignment.BottomEnd).padding(8.dp)) {
                CoverPlayButton(name, playSize, playTag, onPlay)
            }
        }
    }
}

@Composable
fun Eyebrow(text: String, color: Color = Dim, overArt: Boolean = false) {
    Text(text, color = color, fontWeight = FontWeight.Bold,
        letterSpacing = 1.6.sp, maxLines = 1,
        style = MaterialTheme.typography.labelSmall.merge(
            if (overArt) ArtTextStyle else TextStyle.Default))
}

/** Bare icon button (0.5.56): plain glyph, no disc, no
 *  border, no glass -- back/bell/close/player icons all
 *  bare like iOS fullscreen (bundle201) everywhere now.
 *  [bare] stays for call-site compatibility; a disc is
 *  only drawn if a caller explicitly passes bare=false. */
@Composable
fun SolidCircleButton(icon: ImageVector, desc: String, active: Boolean = false,
                      size: Int = 52, iconSize: Int = 24,
                      modifier: Modifier = Modifier,
                      bare: Boolean = true, onClick: () -> Unit) {
    Box(
        modifier.touch48().pressFeedback(pressedScale = 0.92f)
            .buttonSemantics(desc, selected = active)
            .clickable { onClick() },
        contentAlignment = Alignment.Center) {
        Box(
            Modifier.size(size.dp).clip(CircleShape)
                // Bundle201: bare = no glass/solid circle
                // behind the glyph (fullscreen player).
                .then(if (bare) Modifier
                    else if (active) Modifier.background(ToggleOn)
                    else Modifier.themisSurface(CircleShape,
                        Highlight, alpha = 0.78f, lighten = 0.10f)),
            contentAlignment = Alignment.Center) {
            Icon(icon, null, tint = Color.White,
                modifier = Modifier.size(iconSize.dp))
        }
    }
}

@Composable
fun PillBtn(text: String, active: Boolean = false,
            modifier: Modifier = Modifier, compact: Boolean = false,
            onClick: () -> Unit) {
    Box(
        modifier.defaultMinSize(minHeight = 48.dp)
            .pressFeedback(pressedScale = 0.96f)
            .buttonSemantics(text, selected = active)
            .clickable { onClick() },
        contentAlignment = Alignment.Center) {
        Box(
            Modifier.clip(RoundedCornerShape(99.dp))
                // Bundle182: active/selected white fill, black text.
                .then(if (active) Modifier.background(Color.White)
                    else Modifier.themisSurface(
                        RoundedCornerShape(99.dp), Highlight,
                        alpha = 0.78f, lighten = 0.10f))
                .padding(horizontal = if (compact) 12.dp else 18.dp,
                    vertical = if (compact) 6.dp else 10.dp),
            contentAlignment = Alignment.Center) {
            Text(text, color = if (active) Color.Black else Color.White,
                style = if (compact)
                    MaterialTheme.typography.titleSmall
                else MaterialTheme.typography.labelLarge,
                fontWeight = if (compact) FontWeight.Medium
                    else FontWeight.Bold,
                maxLines = 1)
        }
    }
}

@Composable
private fun ShimmerBox(modifier: Modifier,
                       fill: Color = Card,
                       radius: Int = 5) {
    // Exact iOS Shimmer (Loading.swift): a highlight sweeps
    // across the placeholder shape, 1.25s period, gradient
    // clear -> white 0.075 -> clear, band width
    // max(120, w*0.55), phase (t mod 1.25)/1.25*1.5-0.4,
    // offset phase*w*1.9. Was an alpha pulse (foreign).
    var wPx by remember { mutableIntStateOf(0) }
    // One animation-clock phase read inside the offset lambda
    // (layout only, no recomposition). The old per-box
    // withFrameMillis loop recomposed every skeleton box every
    // frame -- dozens of loops on Home = the janky loading
    // sweep Excel flagged Dec 30. Same iOS values: 1.25s
    // period, phase -0.4 -> 1.1, offset phase*w*1.9.
    val sweep = rememberInfiniteTransition(label = "shimmer")
    val phase by sweep.animateFloat(-0.4f, 1.1f,
        infiniteRepeatable(
            tween(1250, easing = androidx.compose.animation
                .core.LinearEasing)),
        label = "shimmerPhase")
    Box(modifier.onSizeChanged { wPx = it.width }
        .clip(RoundedCornerShape(radius.dp))
        .background(fill)) {
        if (wPx > 0) {
            val band = maxOf(120f, wPx * 0.55f)
            Box(Modifier.fillMaxSize()
                .offset { IntOffset(
                    (phase * wPx * 1.9).toInt(), 0) }
                .background(Brush.horizontalGradient(
                    listOf(Color.Transparent,
                        Color.White.copy(alpha = 0.075f),
                        Color.Transparent),
                    startX = 0f, endX = band)))
        }
    }
}

@Composable
fun ShelfSkeleton() {
    // iOS SkeletonShelf exact: header 148x16, gap 12, cards
    // shelfCardWidth square r6 (artRadius) surfaceHi, then
    // 112x11 + 74x10, spacing 8, shelf gap 16, margin 18.
    val cardDp = shelfCardDp(
        androidx.compose.ui.platform.LocalConfiguration.current.screenWidthDp).dp
    Column(Modifier.padding(horizontal = 18.dp, vertical = 12.dp)
        .testTag("home_skeleton")) {
        ShimmerBox(Modifier.width(148.dp).height(16.dp))
        Spacer(Modifier.height(12.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            repeat(3) {
                Column(verticalArrangement =
                    Arrangement.spacedBy(8.dp)) {
                    ShimmerBox(Modifier.size(cardDp),
                        fill = CardRaised, radius = 6)
                    ShimmerBox(Modifier.width(112.dp).height(11.dp))
                    ShimmerBox(Modifier.width(74.dp).height(10.dp))
                }
            }
        }
    }
}

@Composable
fun RowSkeleton(index: Int = 0, last: Boolean = false) {
    // iOS SkeletonTrackRow exact: 48 cover r6 surfaceHi,
    // 168x12 + 104x10 gap 7, trailing 30x10, padding
    // h18 v7, row opacity 1-index*0.07, hairline inset 78.
    Column(Modifier.graphicsLayer {
        alpha = 1f - index * 0.07f }) {
        Row(Modifier.fillMaxWidth()
            .padding(horizontal = 18.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically) {
            ShimmerBox(Modifier.size(48.dp),
                fill = CardRaised, radius = 6)
            Spacer(Modifier.width(12.dp))
            Column(verticalArrangement =
                Arrangement.spacedBy(7.dp)) {
                ShimmerBox(Modifier.width(168.dp).height(12.dp))
                ShimmerBox(Modifier.width(104.dp).height(10.dp))
            }
            Spacer(Modifier.weight(1f))
            ShimmerBox(Modifier.width(30.dp).height(10.dp))
        }
        if (!last) Box(Modifier.fillMaxWidth()
            .padding(start = 78.dp).height(1.dp)
            .background(Hairline))
    }
}

// Kubai line icons (style A): selected tab uses the stroke-2.5
// geometry in white, unselected stroke 2 in Dim -- no Material icons.
data class TabDef(val id: String, val label: String, val tag: String,
                  val selected: ImageVector, val unselected: ImageVector)

/** Bundle189: the docked tab bar as one composable, shared by
 *  the root scaffold and large-sheet footers (SheetDockFooter)
 *  so the dock is stationed identical everywhere (Excel
 *  Dec 27). Solid Dock black, hairline on top, navigation-bar
 *  inset padded inside the bar. tagPrefix keeps sheet clones
 *  distinct in tests ("sheet_tab_home" vs "tab_home"). */
@Composable
fun TabBarRow(selectedTab: String?, badge: Int,
              tagPrefix: String = "",
              onTab: (String) -> Unit) {
    Column(
        Modifier.fillMaxWidth().background(Dock)
            .navigationBarsPadding().testTag(tagPrefix + "tab_bar")) {
        Box(Modifier.fillMaxWidth().height(1.dp)
            .background(ThemisAppearance.borderColor(Hairline)))
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 6.dp)
                .padding(top = 4.dp, bottom = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val tabs = buildList {
                add(TabDef("home", "Home", "tab_home",
                    KubaiIcons.HomeBold, KubaiIcons.Home))
                add(TabDef("discover", "Discover", "tab_discover",
                    KubaiIcons.CompassBold, KubaiIcons.Compass))
                add(TabDef("search", "Search", "tab_search",
                    KubaiIcons.SearchBold, KubaiIcons.Search))
                add(TabDef("library", "Library", "tab_library",
                    KubaiIcons.LibraryBold, KubaiIcons.Library))
                // Five tabs max (M3): Inbox lives at the top
                // of You when social is revealed; its unread
                // badge rides the You tab below.
                add(TabDef("you", "You", "tab_you",
                    KubaiIcons.UserRoundBold, KubaiIcons.UserRound))
            }
            tabs.forEach { def ->
                val selected = selectedTab == def.id
                val tint = if (selected) Color.White else TextTertiary
                Column(
                    Modifier.weight(1f).testTag(tagPrefix + def.tag)
                        .clip(RoundedCornerShape(99.dp))
                        .semantics(mergeDescendants = true) {
                            role = Role.Tab
                            this.selected = selected
                            if (def.id == "you" && badge > 0)
                                contentDescription =
                                    "You, $badge unread"
                        }
                        .clickable { onTab(def.id) }
                        .padding(vertical = 5.dp),
                    horizontalAlignment = Alignment.CenterHorizontally) {
                    Box {
                        Icon(if (selected) def.selected else def.unselected, null,
                            tint = tint, modifier = Modifier.size(24.dp))
                        if (def.id == "you" && badge > 0) {
                            Box(
                                Modifier.align(Alignment.TopEnd)
                                    .offset(x = 11.dp, y = (-6).dp)
                                    .defaultMinSize(minWidth = 16.dp, minHeight = 16.dp)
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(Color.White)
                                    .padding(horizontal = 4.dp)
                                    .testTag(tagPrefix + "inbox_badge"),
                                contentAlignment = Alignment.Center) {
                                Text(if (badge > 99) "99+" else badge.toString(),
                                    color = Color.Black, fontSize = 9.sp,
                                    fontWeight = FontWeight.Bold, maxLines = 1)
                            }
                        }
                    }
                    Spacer(Modifier.height(2.dp))
                    Text(def.label, color = tint, fontSize = 11.5.sp, maxLines = 1,
                        softWrap = false, overflow = TextOverflow.Ellipsis,
                        fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium)
                }
            }
        }
    }
}

/** Bundle189 sheet dock: miniplayer pill (when a track
 *  exists) floating MiniTabGap above a TabBarRow clone, as
 *  the footer of large ModalBottomSheets (add-to-playlist,
 *  queue, track actions) so the dock stays stationed even
 *  where the sheet covers the root one. Tab tap dismisses
 *  the sheet, then switches (root switchTab also closes
 *  drawer / YouTube connect / full player). Mini tap
 *  dismisses and opens the full player. Keyboard up hides
 *  the footer (composer/field owns the bottom). Small
 *  share/action-poster/report/speed sheets stay dock-free
 *  (exception: they dim the dock and return it). */
@Composable
fun SheetDockFooter(actions: Actions, onDismiss: () -> Unit) {
    val sheetDjSwitch = rememberDjSwitch(
        hasTrack = actions.currentTrack != null,
        playing = actions.playerPlaying,
        nextArtist = actions.queue
            .getOrNull(actions.queueIndex + 1)?.displayArtist,
        toggle = actions.togglePlayer,
        next = actions.nextPlayer,
        queue = actions.queue,
        queueIndex = actions.queueIndex,
        seekToIndex = actions.seekToQueueIndex,
    )
    if (WindowInsets.ime.getBottom(LocalDensity.current) > 0) return
    Column(Modifier.fillMaxWidth().testTag("sheet_dock")) {
        actions.currentTrack?.let { cur ->
            Spacer(Modifier.height(12.dp))
            MiniPlayer(cur, actions.playerPlaying,
                progressProvider = actions.playerProgressProvider,
                onOpen = { onDismiss(); actions.openPlayer() },
                onToggle = actions.togglePlayer,
                onPrev = actions.prevPlayer,
                onNext = actions.nextPlayer,
                onDjSwitch = sheetDjSwitch,
                liked = cur.videoId in actions.likedIds,
                onLike = { actions.toggleLike(cur) })
            Spacer(Modifier.height(MiniTabGap))
        }
        TabBarRow(actions.currentTab, actions.tabBadge,
            tagPrefix = "sheet_") { id ->
            onDismiss()
            actions.switchTab(id)
        }
    }
}

// ---- Inbox badge / local notification ----
// No FCM/push exists: this notification is posted by the in-app 30s
// poll when unread increases. On most launchers the notification's
// setNumber is also the launcher-icon badge count (ShortcutBadger-
// free); launchers that ignore notification badges show no number,
// and nothing here can change that without push or a badger library.
private const val INBOX_CHANNEL = "themis_messages_v2" // HIGH; themis_inbox was DEFAULT, importance immutable
// 2101: media notification owns 2001 (0.5.8); the old 1001
// collided with Media3's default media ID.
private const val INBOX_NOTIF_ID = 2101

private fun ensureInboxChannel(ctx: Context) {
    val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
    nm.deleteNotificationChannel("themis_inbox")
    if (nm.getNotificationChannel(INBOX_CHANNEL) == null) {
        nm.createNotificationChannel(
            NotificationChannel(INBOX_CHANNEL, "Messages",
                NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Messages, shared songs and new followers"
                setShowBadge(true)
                lockscreenVisibility =
                    android.app.Notification.VISIBILITY_PRIVATE
            })
    }
}

private fun showInboxNotification(ctx: Context, info: UnreadInfo): Boolean {
    if (info.unread <= 0) return false
    if (Build.VERSION.SDK_INT >= 33 &&
        ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS)
        != PackageManager.PERMISSION_GRANTED) return false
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
        .setSmallIcon(R.drawable.ic_stat_themis)
        .setContentTitle(title)
        .setContentText(text)
        .apply { info.latestText?.let { setStyle(NotificationCompat.BigTextStyle().bigText(it)) } }
        .setNumber(info.unread)
        .setBadgeIconType(NotificationCompat.BADGE_ICON_SMALL)
        .setCategory(NotificationCompat.CATEGORY_MESSAGE)
        .setPriority(NotificationCompat.PRIORITY_HIGH)
        .setAutoCancel(true)
        .setOnlyAlertOnce(false)
        .setContentIntent(pi)
        .build()
    return runCatching {
        ctx.getSystemService(NotificationManager::class.java)
            ?.notify(INBOX_NOTIF_ID, notif)
    }.isSuccess
}

private fun clearInboxNotification(ctx: Context) {
    ctx.getSystemService(NotificationManager::class.java)?.cancel(INBOX_NOTIF_ID)
}

class MainActivity : ComponentActivity() {
    // Proof hook: force the social layer hidden (before-shot) even for
    // an account that already follows someone. Normal launches omit it.
    private var forceSocialHidden by mutableStateOf(false)
    // Proof hook: demo conversations for inbox/thread screenshots.
    private var chatProofDemo by mutableStateOf(false)
    // Bumped when a message notification is tapped (open_inbox extra).
    private var openInboxSignal by mutableIntStateOf(0)
    // Share deep link (themis://… or https://themis.dkit.name.ng/s/…),
    // held until MainScreen composes (after login), then consumed.
    private var deepLink by mutableStateOf<ShareLinks.DeepLink?>(null)
    private var deepLinkSignal by mutableIntStateOf(0)
    // Home-screen quick action (long-press icon), parity12.
    private var shortcutKind by mutableStateOf("")
    private var shortcutSignal by mutableIntStateOf(0)
    // Opening animation: cold start only (not auth return / restore).
    // Proof hooks freeze one frame for CI screenshots; normal launches
    // never set them.
    private var showSplash by mutableStateOf(true)
    private var splashProofProgress by mutableStateOf<Float?>(null)
    private var splashProofReduced by mutableStateOf(false)
    private var splashSession by mutableIntStateOf(0)

    override fun onCreate(savedInstanceState: Bundle?) {
        // targetSdk 35 forces edge-to-edge on Android 15+ and OEM
        // skins (Infinix/XOS) do it earlier: opt in explicitly with
        // light icons on black, then pad every screen by the real
        // safe-drawing insets at the root (ThemisApp) instead of
        // fixed dp guesses that slide under the status bar.
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
        )
        super.onCreate(savedInstanceState)
        ThemisAppearance.init(this)
        Api.init(this)
        // 0.5.58 wallpaper stop-loss: reconcile lock-art
        // ownership on app start (user-changed wallpaper wins;
        // toggle-off restore that never ran still lands).
        LockscreenArt.reconcile(this)
        // Bundle197: disk lyrics cache dir (instant panel
        // open after process death, no spinner when cached).
        LyricsCache.init(this)
        // Background notification poll (messages/shares/follows);
        // the in-app 15s poll below covers the foreground.
        // Deferred: WorkManager setup is not first-paint work.
        android.os.Handler(android.os.Looper.getMainLooper())
            .postDelayed(
                { NotificationCentre.scheduleWorker(this) }, 5_000)
        // FCM token fetch/register; silent no-op until a Firebase
        // project + google-services.json exist (Push.kt).
        // Deferred behind first paint: registration is never
        // urgent and its POST must not queue ahead of home.
        android.os.Handler(android.os.Looper.getMainLooper())
            .postDelayed({ PushRegistration.refresh(this) }, 10_000)
        OnDeviceResolver.init(this)
        // Offline downloads + imported audio: load records,
        // repair from disk (a stat per record), resume queued
        // downloads. Off the main thread: a huge library on an
        // old device blocked first frame on disk scans. Both
        // publish records via StateFlow and every lookup
        // already handles not-yet-initialised, so UI/playback
        // simply see them land a beat later.
        Thread {
            Downloads.init(applicationContext)
            LocalImports.init(applicationContext)
        }.apply { isDaemon = true; name = "themis-boot-io" }.start()
        forceSocialHidden = intent?.getBooleanExtra("force_social_hidden", false) ?: false
        chatProofDemo = intent?.getBooleanExtra("chat_proof_demo", false) ?: false
        if (intent?.getBooleanExtra("open_inbox", false) == true) openInboxSignal = 1
        intent?.getStringExtra("open_chat_handle")?.let {
            if (it.isNotBlank()) PushNav.pendingHandle = it
        }
        val authReturn = handleAuthIntent(intent)
        ShareLinks.parse(intent?.data)?.let { deepLink = it; deepLinkSignal = 1 }
        intent?.getStringExtra("shortcut_kind")?.let {
            shortcutKind = it; shortcutSignal = 1
        }
        splashProofProgress =
            if (intent?.hasExtra("splash_proof_progress") == true)
                intent?.getFloatExtra("splash_proof_progress", 0f) else null
        splashProofReduced =
            intent?.getBooleanExtra("splash_proof_reduced", false) ?: false
        showSplash = (savedInstanceState == null && !authReturn) ||
            splashProofProgress != null || splashProofReduced
        setContent {
            ThemisApp(
                forceSocialHidden, openInboxSignal, chatProofDemo,
                showSplash, splashProofProgress, splashProofReduced,
                splashSession, deepLink, deepLinkSignal,
                shortcutKind, shortcutSignal,
            )
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        forceSocialHidden = intent.getBooleanExtra("force_social_hidden", false)
        chatProofDemo = intent.getBooleanExtra("chat_proof_demo", false)
        if (intent.getBooleanExtra("open_inbox", false)) openInboxSignal++
        intent.getStringExtra("open_chat_handle")?.let {
            if (it.isNotBlank()) PushNav.pendingHandle = it
        }
        ShareLinks.parse(intent.data)?.let { deepLink = it; deepLinkSignal++ }
        intent.getStringExtra("shortcut_kind")?.let {
            shortcutKind = it; shortcutSignal++
        }
        // Proof launches reuse this singleTop activity: refresh the
        // splash hooks and bump the session so overlay state resets.
        if (intent.hasExtra("splash_proof_progress") ||
            intent.hasExtra("splash_proof_reduced")) {
            splashProofProgress =
                if (intent.hasExtra("splash_proof_progress"))
                    intent.getFloatExtra("splash_proof_progress", 0f) else null
            splashProofReduced =
                intent.getBooleanExtra("splash_proof_reduced", false)
            showSplash = true
            splashSession++
            return
        }
        if (handleAuthIntent(intent)) recreate()
    }

    /** Google sign-in returns to themis://auth?t=<session token>.
     *  Custom schemes are claimable by any app/link, so a token
     *  is adopted ONLY when this app started the Google web
     *  flow in the last 10 minutes (pref stamped at the tap,
     *  consumed on use) -- an unsolicited themis://auth link
     *  must not sign the phone into someone else's account. */
    private fun handleAuthIntent(intent: Intent?): Boolean {
        val data = intent?.data ?: return false
        if (data.scheme == "themis" && data.host == "auth") {
            val t = data.getQueryParameter("t")
            if (t.isNullOrBlank()) return false
            val prefs = getSharedPreferences(
                "themis", MODE_PRIVATE)
            val started = prefs.getLong(
                "google_auth_started_ms", 0L)
            prefs.edit().remove("google_auth_started_ms")
                .apply()
            val fresh = started > 0 &&
                System.currentTimeMillis() - started in
                    0..10 * 60_000L
            if (!fresh) {
                Api.logProof("auth deep link refused: " +
                    "no in-app Google flow in last 10m")
                return false
            }
            Api.adoptToken(t); return true
        }
        return false
    }
}

/**
 * Tap feel (0.5.10-prepared): iPhone PressScale (Motion.swift)
 * shrinks the control on a spring (response 0.22, damping 0.72)
 * with a light haptic; 0.5.8 killed the Android ripple box by
 * drawing NOTHING, so taps felt dead ("doesn't do blur box/feel").
 * This indication is the general replacement for every foundation
 * clickable/combinedClickable in the app (rows, dock tabs, pills,
 * sheet rows, mini-player and transport boxes): a content shrink only
 * (Excel: no soft glow, no box)
 * on the same spring. Shrink is size-aware: small controls move
 * like iPhone icons, full-width rows barely move. No haptic here: iPhone rows/tabs/sheet rows
 * are PlainHit (no haptic); haptics live in pressFeedback() below,
 * on the surfaces iPhone gives PressScale.
 */
internal object PressFeedbackIndication : IndicationNodeFactory {
    override fun create(
        interactionSource: InteractionSource,
    ): DelegatableNode = PressFeedbackNode(interactionSource)
    override fun equals(other: Any?): Boolean = other === this
    override fun hashCode(): Int = System.identityHashCode(this)
}

private class PressFeedbackNode(
    private val interactionSource: InteractionSource,
) : Modifier.Node(), DrawModifierNode {
    private val press = Animatable(0f)
    private var pressed = false
    private var focused = false
    private var animJob: Job? = null

    override fun onAttach() {
        coroutineScope.launch {
            interactionSource.interactions.collect { interaction ->
                when (interaction) {
                    is PressInteraction.Press -> {
                        pressed = true; animateToTarget()
                    }
                    is PressInteraction.Release,
                    is PressInteraction.Cancel -> {
                        pressed = false; animateToTarget()
                    }
                    is FocusInteraction.Focus -> {
                        focused = true; animateToTarget()
                    }
                    is FocusInteraction.Unfocus -> {
                        focused = false; animateToTarget()
                    }
                }
            }
        }
    }

    private fun animateToTarget() {
        // Keyboard/remote focus gets a quieter version of the
        // same shrink so focus is visible without a Material box.
        val target = when {
            pressed -> 1f
            focused -> 0.55f
            else -> 0f
        }
        animJob?.cancel()
        animJob = coroutineScope.launch {
            // iPhone spring(response: 0.22, dampingFraction: 0.72);
            // stiffness ~= (2*pi/0.22)^2 ~= 816.
            press.animateTo(
                target,
                spring(dampingRatio = 0.72f, stiffness = 800f),
            )
        }
    }

    override fun ContentDrawScope.draw() {
        val p = press.value
        if (p <= 0.001f) {
            drawContent()
            return
        }
        // Excel 2026-12-21: no soft glow, no box. Shrink only.
        val maxDimDp = maxOf(size.width, size.height) / density
        val shrink = (2.6f / maxDimDp).coerceIn(0.005f, 0.06f)
        val scale = 1f - shrink * p
        val scope = this
        withTransform({ scale(scale, scale, center) }) {
            scope.drawContent()
        }
    }
}

/**
 * Whole-control press feel for the surfaces iPhone gives
 * PressScale + light haptic (player transport, like, mini-player
 * controls) and for the shared SolidCircleButton/PillBtn
 * definitions, so every call site inherits it. Observes the
 * pointer without consuming it: click, long-press and scroll
 * keep working exactly as before; moving past touch slop (a
 * scroll taking over) cancels the pressed look. Material
 * IconButtons need this because they use their own ripple
 * indication, not LocalIndication.
 */
@Composable
fun Modifier.pressFeedback(
    pressedScale: Float = 0.94f,
    haptic: Boolean = true,
): Modifier {
    val haptics = LocalHapticFeedback.current
    var pressed by remember { mutableStateOf(false) }
    val anim = remember { Animatable(0f) }
    LaunchedEffect(pressed) {
        anim.animateTo(
            if (pressed) 1f else 0f,
            spring(dampingRatio = 0.72f, stiffness = 800f),
        )
    }
    return this
        .graphicsLayer {
            val p = anim.value
            val s = 1f - (1f - pressedScale) * p
            scaleX = s
            scaleY = s
            alpha = 1f - 0.06f * p.coerceIn(0f, 1f)
        }
        .pointerInput(Unit) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false)
                pressed = true
                if (haptic) haptics.performHapticFeedback(
                    HapticFeedbackType.TextHandleMove)
                while (true) {
                    val event = awaitPointerEvent()
                    val change = event.changes
                        .firstOrNull { it.id == down.id } ?: break
                    if (!change.pressed) break
                    if ((change.position - down.position)
                            .getDistance() >
                        viewConfiguration.touchSlop) break
                }
                pressed = false
            }
        }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ThemisApp(
    forceSocialHidden: Boolean = false,
    openInboxSignal: Int = 0,
    chatProofDemo: Boolean = false,
    showSplash: Boolean = false,
    splashProofProgress: Float? = null,
    splashProofReduced: Boolean = false,
    splashSession: Int = 0,
    deepLink: ShareLinks.DeepLink? = null,
    deepLinkSignal: Int = 0,
    shortcutKind: String = "",
    shortcutSignal: Int = 0,
) {
    // Appearance truth for proof tests that compose ThemisApp
    // directly (MainActivity also inits it in onCreate).
    val appearanceCtx = LocalContext.current
    remember { ThemisAppearance.init(appearanceCtx) }
    // THEMIS identity: black and white only. No Material You dynamic color.
    // Every slot filled B/W so no stock Material colour (mauve chip,
    // tinted switch/slider/menu) can leak through. Dynamic color OFF.
    val scheme = darkColorScheme(
        primary = Color.White, onPrimary = Color.Black,
        primaryContainer = Color.White, onPrimaryContainer = Color.Black,
        secondary = Color.White, onSecondary = Color.Black,
        secondaryContainer = Color.White, onSecondaryContainer = Color.Black,
        tertiary = Color.White, onTertiary = Color.Black,
        tertiaryContainer = Highlight, onTertiaryContainer = Color.White,
        background = Bg, onBackground = Color.White,
        surface = Card, onSurface = Color.White,
        surfaceVariant = CardRaised, onSurfaceVariant = Dim,
        surfaceTint = Color.Transparent,
        surfaceContainerLowest = Color.Black,
        surfaceContainerLow = Bg, surfaceContainer = Card,
        surfaceContainerHigh = CardRaised, surfaceContainerHighest = Highlight,
        outline = Color(0xFF2C2C2C), outlineVariant = Color(0xFF242424),
        inverseSurface = Color.White, inverseOnSurface = Color.Black,
        inversePrimary = Color.Black,
        error = Color.White, onError = Color.Black,
        errorContainer = Highlight, onErrorContainer = Color.White,
        scrim = Color.Black,
    )
    MaterialTheme(colorScheme = scheme, typography = ThemisType, shapes = Shapes(
        extraSmall = RoundedCornerShape(8.dp), small = RoundedCornerShape(12.dp),
        medium = RoundedCornerShape(16.dp), large = RoundedCornerShape(20.dp),
        extraLarge = RoundedCornerShape(28.dp))) {
        // Density scaling, general: cap fontScale so OEM display-size
        // / font-size settings (Infinix large-font defaults) cannot
        // blow fixed-height chrome (mini-player, dock, headers) into
        // clipped text, while still honouring moderate scaling.
        // Layout dp density itself is never overridden.
        val baseDensity = LocalDensity.current
        val cappedDensity = Density(
            baseDensity.density,
            baseDensity.fontScale.coerceIn(0.85f, 1.15f),
        )
        // Tap feel at the theme root, generally (0.5.10-prepared):
        // foundation clickables get PressFeedbackIndication
        // (content shrink only; Excel: no soft glow, no box).
        // Material ripple stays transparent -- no state layer.
        CompositionLocalProvider(
            LocalTextStyle provides TextStyle(fontFamily = Figtree),
            LocalDensity provides cappedDensity,
            LocalIndication provides PressFeedbackIndication,
            LocalRippleConfiguration provides RippleConfiguration(
                color = Color.Transparent),
        ) {
        Box(Modifier.fillMaxSize().background(Bg)) {
        // Edge-to-edge (0.5.11 black-band fix): root pads sides
        // only, so screen backgrounds (player cover wash) draw
        // behind the transparent status bar instead of a black
        // band above them. Foreground top inset is applied per
        // surface below (MainScreen content, login, onboarding,
        // player column). Bottom inset is NOT consumed here
        // (bundle185 docked tab bar): the tab bar pads the
        // navigation-bar inset inside itself so its Dock colour
        // reaches the physical bottom edge, and login /
        // onboarding / player / thread composer pad their own
        // bottoms the same way. Splash full-bleed.
        Surface(
            Modifier.fillMaxSize()
                .windowInsetsPadding(WindowInsets.safeDrawing.only(
                    WindowInsetsSides.Horizontal)),
            color = Bg,
        ) {
            val appCtx = LocalContext.current
            // Token-first boot: a saved session + its cached
            // identity paint MainScreen immediately; GET me
            // revalidates in the background instead of gating
            // first paint on a slow/dropped connection (the old
            // gate spun WavyLoader for the full 20s connect +
            // 90s read timeout on bad networks). The cache is
            // keyed by username and only seeded when the current
            // token belongs to that saved account, so a switch
            // can never paint the previous account. No cache
            // (fresh login, token rotation) still gates on me
            // once, then caches. A 401 revalidation clears the
            // session and routes to login exactly as before.
            fun cachedMeForCurrentToken(): JSONObject? {
                val tok = Api.currentToken() ?: return null
                val uname = Accounts.list(appCtx)
                    .firstOrNull { it.token == tok }?.username
                    ?: return null
                val raw = appCtx.getSharedPreferences(
                    "themis", android.content.Context.MODE_PRIVATE)
                    .getString("cached_me", null) ?: return null
                val byUser = runCatching { JSONObject(raw) }
                    .getOrNull() ?: return null
                val mine = byUser.optJSONObject(uname) ?: return null
                return mine.takeIf {
                    it.optStr("username") == uname }
            }
            fun saveCachedMe(meJson: JSONObject) {
                val uname = meJson.optStr("username")
                if (uname.isBlank()) return
                val prefs = appCtx.getSharedPreferences(
                    "themis", android.content.Context.MODE_PRIVATE)
                val byUser = runCatching {
                    JSONObject(prefs.getString("cached_me", null)
                        ?: "{}")
                }.getOrDefault(JSONObject())
                byUser.put(uname, meJson)
                prefs.edit().putString("cached_me", byUser.toString())
                    .apply()
            }
            fun dropCachedMe(uname: String) {
                if (uname.isBlank()) return
                val prefs = appCtx.getSharedPreferences(
                    "themis", android.content.Context.MODE_PRIVATE)
                val byUser = runCatching {
                    JSONObject(prefs.getString("cached_me", null)
                        ?: "{}")
                }.getOrNull() ?: return
                byUser.remove(uname)
                prefs.edit().putString("cached_me", byUser.toString())
                    .apply()
            }
            val seededMe = remember {
                runCatching { cachedMeForCurrentToken() }.getOrNull() }
            var me by remember { mutableStateOf(seededMe) }
            var checking by remember {
                mutableStateOf(
                    runCatching { Api.hasSession() }
                        .getOrDefault(false) && seededMe == null) }
            var onboarded by remember {
                mutableStateOf(seededMe?.let {
                    val uname = it.optStr("username")
                    appCtx.getSharedPreferences(
                        "themis", android.content.Context.MODE_PRIVATE)
                        .getBoolean("onboarded_$uname", false) ||
                        it.optBoolean("onboarded", true)
                } ?: true)
            }
            val expired by Api.sessionExpired.collectAsState()
            val scope = rememberCoroutineScope()

            suspend fun refreshMe() {
                if (!Api.hasSession()) { me = null; checking = false; return }
                runCatching { Api.me() }
                    .onSuccess {
                        me = it
                        val uname = it.optStr("username")
                        // Multi-account: keep this account saved so
                        // switching never needs a fresh sign-in.
                        Api.currentToken()?.let { tok ->
                            Accounts.save(appCtx, uname, tok)
                        }
                        saveCachedMe(it)
                        val localDone = appCtx.getSharedPreferences(
                            "themis", android.content.Context.MODE_PRIVATE)
                            .getBoolean("onboarded_$uname", false)
                        // First-time only: once done/skipped on this
                        // device, never repeat -- even if the server
                        // still reports onboarded=false.
                        onboarded = localDone ||
                            it.optBoolean("onboarded", true)
                        Api.sessionExpired.value = false
                    }
                    .onFailure {
                        if (it is ApiException && it.code == 401) {
                            dropCachedMe(me?.optStr("username").orEmpty())
                            Api.clearSession(); me = null
                        }
                        // Offline/slow revalidation keeps the
                        // cached identity on screen; only a
                        // cache-less boot falls back to the
                        // placeholder, as before.
                        else if (me == null) me = JSONObject().put("username", "personal")
                    }
                checking = false
            }

            LaunchedEffect(Unit) { refreshMe() }
            LaunchedEffect(expired) {
                if (expired && me != null) {
                    dropCachedMe(me?.optStr("username").orEmpty())
                    Api.clearSession(); me = null; checking = false
                }
            }

            when {
                checking -> Box(Modifier.fillMaxSize(), Alignment.Center) {
                    WavyLoader()
                }
                me == null -> LoginScreen { scope.launch { checking = true; refreshMe() } }
                !onboarded -> OnboardingScreen {
                    val uname = me?.optStr("username").orEmpty()
                    appCtx.getSharedPreferences(
                        "themis", android.content.Context.MODE_PRIVATE)
                        .edit().putBoolean("onboarded_$uname", true).apply()
                    onboarded = true
                }
                else -> MainScreen(me!!, forceSocialHidden, openInboxSignal,
                    chatProofDemo, deepLink, deepLinkSignal,
                    shortcutKind, shortcutSignal,
                    onSwitchAccount = {
                        NowPlayingWidget.clear(appCtx)
                        // Token already adopted by the switcher:
                        // seed that account's cached identity, or
                        // gate on me -- never keep showing the
                        // previous account under the new token.
                        val seeded = cachedMeForCurrentToken()
                        me = seeded
                        checking = seeded == null
                        scope.launch { refreshMe() }
                    },
                    onAddAccount = {
                        // Current account stays saved; login adds the
                        // next one, refreshMe saves it too.
                        NowPlayingWidget.clear(appCtx)
                        Api.clearSession(); me = null
                    }) {
                    // Last-track snapshot is account data: never let
                    // the widget resume it for the next sign-in.
                    NowPlayingWidget.clear(appCtx)
                    dropCachedMe(me?.optStr("username").orEmpty())
                    Accounts.remove(appCtx,
                        me?.optStr("username").orEmpty())
                    Api.clearSession(); me = null
                }
            }
        }
        // Opening animation overlays the app while it loads underneath;
        // it never gates session checks, first paint, or playback.
        if (showSplash) {
            key(splashSession) {
                OpeningSplashOverlay(splashProofProgress, splashProofReduced)
            }
        }
        // Android204: launch update check + popup (silent offline,
        // Later snoozes 24h). Dialog overlays every screen.
        UpdatePopupHost()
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
    // Signup has no password-register endpoint: email code/Google only.
    // Force code mode even if stale password state survives a toggle.
    val effectiveMode = if (signup) "code" else mode

    fun fail(e: Throwable) {
        busy = false
        status = (e as? ApiException)?.message ?: "Could not reach THEMIS. Check your connection."
    }

    @Composable
    fun field(label: String, value: String, tag: String, secure: Boolean = false,
              keyboard: KeyboardType = KeyboardType.Text, onChange: (String) -> Unit) {
        Column {
            Text(label.uppercase(), color = Dim, fontSize = 11.sp, fontWeight = FontWeight.Medium,
                letterSpacing = 1.2.sp)
            Spacer(Modifier.height(6.dp))
            Box(
                Modifier.fillMaxWidth().height(48.dp)
                    .clip(RoundedCornerShape(12.dp)).background(Color(0xFF1A1A1A))
                    .border(1.dp, Color(0xFF242424), RoundedCornerShape(12.dp))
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
            else Text(title, color = Color.Black, fontSize = 16.sp, fontWeight = FontWeight.Medium)
        }
    }

    Column(
        Modifier.fillMaxSize().background(Bg).verticalScroll(rememberScrollState())
            .windowInsetsPadding(WindowInsets.statusBars)
            .navigationBarsPadding()
            .padding(horizontal = 16.dp),
    ) {
        Spacer(Modifier.height(48.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            // Real THEMIS wave mark (same asset as the launcher icon /
            // iOS LaunchLogo), not the old TH box.
            Image(
                painter = painterResource(R.drawable.themis_wave_logo),
                contentDescription = "THEMIS",
                modifier = Modifier.size(40.dp, 34.dp).testTag("login_wave_logo"),
            )
            Spacer(Modifier.width(10.dp))
            Text("THEMIS · PERSONAL RADIO", color = Dim, fontSize = 11.sp,
                fontWeight = FontWeight.Medium, fontFamily = FontFamily.Monospace,
                letterSpacing = 2.sp)
        }
        Spacer(Modifier.height(18.dp))
        Text("Your taste.\nYour frequency.", color = Color.White, fontSize = 34.sp,
            fontWeight = FontWeight.Medium, lineHeight = 38.sp)
        Spacer(Modifier.height(10.dp))
        Text("Your library, likes and queue, everywhere.",
            color = Dim, fontSize = 14.sp, lineHeight = 20.sp)
        Spacer(Modifier.height(24.dp))

        Column(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp))
                .background(Color(0xFF121212))
                .border(1.dp, Color(0xFF1A1A1A), RoundedCornerShape(8.dp))
                .padding(22.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text("ACCOUNT ACCESS", color = Dim, fontSize = 11.sp, fontWeight = FontWeight.Medium,
                fontFamily = FontFamily.Monospace, letterSpacing = 1.6.sp)
            Spacer(Modifier.height(16.dp))
            Row(
                Modifier.fillMaxWidth().clip(CircleShape).background(Color(0xFF1A1A1A))
                    .border(1.dp, Color(0xFF242424), CircleShape).padding(4.dp),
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
                            fontSize = 13.sp, fontWeight = FontWeight.Medium)
                    }
                }
            }
            Spacer(Modifier.height(20.dp))
            Text(if (signup) "Create your account" else "Welcome back", color = Color.White,
                fontSize = 26.sp, fontWeight = FontWeight.Medium)
            Spacer(Modifier.height(8.dp))
            Text(
                when (effectiveMode) {
                    "password" -> "Sign in with your email and password."
                    "username" -> "Sign in with your username and password."
                    else -> if (signup)
                        "Start with a one-time code. You can pick your artists next."
                    else "Sign in with a one-time code. No password to remember."
                },
                color = Dim, fontSize = 14.sp,
            )
            Spacer(Modifier.height(18.dp))

            // Google first, like iPhone. Native Credential Manager sheet
            // inside THEMIS; Custom Tab web flow only as fallback.
            Box(
                Modifier.fillMaxWidth().height(50.dp).clip(CircleShape).background(Color.White)
                    .clickable(enabled = !busy) {
                        busy = true; status = ""
                        scope.launch {
                            try {
                                Api.googleNative(googleIdToken(ctx))
                                busy = false; onDone()
                            } catch (e: GetCredentialCancellationException) {
                                busy = false // user dismissed the sheet
                            } catch (e: NoCredentialException) {
                                busy = false
                                ctx.getSharedPreferences("themis",
                                    android.content.Context.MODE_PRIVATE)
                                    .edit().putLong(
                                        "google_auth_started_ms",
                                        System.currentTimeMillis())
                                    .apply()
                                openInAppBrowser(ctx, "$BASE/auth/google?native=1")
                            } catch (e: Exception) {
                                // e.g. Android OAuth client / SHA-1 not yet
                                // registered: web flow in a real Custom Tab.
                                busy = false
                                ctx.getSharedPreferences("themis",
                                    android.content.Context.MODE_PRIVATE)
                                    .edit().putLong(
                                        "google_auth_started_ms",
                                        System.currentTimeMillis())
                                    .apply()
                                openInAppBrowser(ctx, "$BASE/auth/google?native=1")
                            }
                        }
                    }
                    .testTag("login_google"),
                contentAlignment = Alignment.Center,
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("G", color = Color(0xFF4285F4), fontSize = 18.sp,
                        fontWeight = FontWeight.Bold)
                    Spacer(Modifier.width(11.dp))
                    Text(if (busy) "Opening Google" else "Continue with Google", color = Color.Black, fontSize = 14.sp,
                        fontWeight = FontWeight.Medium)
                }
            }
            Spacer(Modifier.height(18.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f).height(1.dp).background(Color(0xFF242424)))
                Text("  OR  ", color = Dim, fontSize = 11.sp, fontFamily = FontFamily.Monospace,
                    letterSpacing = 1.4.sp)
                Box(Modifier.weight(1f).height(1.dp).background(Color(0xFF242424)))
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
                when (effectiveMode) {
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
                    if (effectiveMode == "code") "Email me a code" else "Sign in", "login_submit",
                    enabled = when (effectiveMode) {
                        "username" -> username.isNotBlank() && password.isNotEmpty()
                        "password" -> email.isNotBlank() && password.isNotEmpty()
                        else -> email.contains("@")
                    },
                ) {
                    busy = true; status = ""
                    scope.launch {
                        runCatching {
                            when (effectiveMode) {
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
            if (signup) {
                Text("New accounts use an email code or Google.", color = Dim, fontSize = 13.sp)
            } else Row(horizontalArrangement = Arrangement.spacedBy(18.dp)) {
                TextButton(onClick = {
                    mode = if (mode == "code") "password" else "code"; status = ""
                }) {
                    Text(if (mode == "code") "Use password" else "Use an email code",
                        color = Dim, fontSize = 13.sp)
                }
                TextButton(onClick = {
                    mode = if (mode == "username") "password" else "username"
                    status = ""
                }) {
                    Text(if (mode == "username") "Use email & password"
                        else "Use username & password",
                        color = Dim, fontSize = 13.sp)
                }
            }
            Spacer(Modifier.height(8.dp))
            Text("NO ADS · NO AUTOPLAY · PLAYS STAY YOURS", color = Dim,
                fontSize = 10.5.sp, fontWeight = FontWeight.Medium,
                fontFamily = FontFamily.Monospace, letterSpacing = 0.8.sp,
                maxLines = 1, softWrap = false)
        }
        Spacer(Modifier.height(32.dp))
    }
}

@Composable
fun OnboardingScreen(onDone: () -> Unit) {
    // Excel's rule (same as iOS): pick 2-3 artists, no import required.
    // The picker requires 2 and allows up to 3.
    val minPicks = 2
    val maxPicks = 3
    // Country from the device locale seeds the first algorithm: it goes
    // with the artist grid request (regional charts) and the save below.
    val country = remember { java.util.Locale.getDefault().country.uppercase() }
    var artists by remember { mutableStateOf<List<Pair<String, String>>>(emptyList()) }
    var picked by remember { mutableStateOf<Set<String>>(emptySet()) }
    var status by remember { mutableStateOf("Loading artists…") }
    var query by remember { mutableStateOf("") }
    var saving by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    var loadSeq by remember { mutableIntStateOf(0) }
    suspend fun load(q: String) {
        val seq = ++loadSeq
        runCatching {
            val params = if (q.isBlank()) mapOf("limit" to "30", "country" to country)
                else mapOf("limit" to "30", "q" to q, "country" to country)
            val items = Api.get("explore/artists", params).optJSONArray("items")
            val out = mutableListOf<Pair<String, String>>()
            if (items != null) for (i in 0 until items.length()) {
                val o = items.optJSONObject(i) ?: continue
                val name = cleanArtistName(o.optStr("name"))
                if (name.isNotBlank()) out += name to o.optStr("image")
            }
            if (seq != loadSeq) return@runCatching
            if (out.isEmpty() && q.isNotBlank()) {
                // Catalogue artist index misses real artists (zayleveltan,
                // wavestar): fall back to song search and surface the
                // artists behind the results, covers included.
                val found = runCatching { Api.search(q) }.getOrNull()
                val seen = linkedMapOf<String, String>()
                listOf("artist_tracks", "results", "similar").forEach { key ->
                    found?.optJSONArray(key).tracks().forEach { t ->
                        if (t.displayArtist.isNotBlank() && t.displayArtist != "Unknown Artist")
                            seen.putIfAbsent(t.displayArtist, t.art(240) ?: "")
                    }
                }
                val seed = cleanArtistName(
                    found?.optJSONObject("seed")?.optStr("artist"))
                if (seed.isNotBlank() && seed !in seen)
                    seen[seed] = found?.optJSONArray("results").tracks()
                        .firstOrNull()?.art(240) ?: ""
                if (seq != loadSeq) return@runCatching
                if (seen.isNotEmpty()) {
                    artists = seen.entries.map { it.key to it.value }
                    status = ""
                    return@runCatching
                }
            }
            if (out.isEmpty() && q.isBlank()) {
                // Never dead-end the picker (iOS parity): if the server has
                // no artists, offer the fallback names so picks still save.
                artists = listOf("Burna Boy", "Wizkid", "Davido", "Tems", "Asake",
                    "Rema", "Drake", "Taylor Swift", "The Weeknd", "Beyoncé",
                    "Ed Sheeran", "Coldplay").map { it to "" }
                status = ""
            } else {
                artists = out
                status = if (out.isEmpty()) "No artists found." else ""
            }
        }.onFailure {
            if (seq != loadSeq) return@onFailure
            if (q.isBlank() && artists.isEmpty()) {
                artists = listOf("Burna Boy", "Wizkid", "Davido", "Tems", "Asake",
                    "Rema", "Drake", "Taylor Swift", "The Weeknd", "Beyoncé",
                    "Ed Sheeran", "Coldplay").map { it to "" }
                status = ""
            } else if (artists.isEmpty()) status = "Could not load artists." else status = ""
        }
    }
    LaunchedEffect(query) {
        // Clearing the search restores the default grid, not stale results.
        kotlinx.coroutines.delay(350); load(query.trim())
    }
    suspend fun save(skip: Boolean = false): Boolean = runCatching {
        Api.post("auth/onboarding", JSONObject()
            .put("artists", JSONArray(picked.toList()))
            .put("country", country)
            .put("locale", java.util.Locale.getDefault().toLanguageTag())
            .put("skip", skip))
    }.isSuccess
    Column(Modifier.fillMaxSize().background(Bg)
        .windowInsetsPadding(WindowInsets.statusBars)
        .navigationBarsPadding()
        .padding(vertical = 20.dp)) {
        Spacer(Modifier.height(24.dp))
        Text("Pick your artists", color = Color.White, fontSize = 32.sp,
            fontWeight = FontWeight.Bold,
            modifier = Modifier.padding(horizontal = 16.dp))
        Text(
            if (picked.size < minPicks)
                "Pick at least $minPicks artists (${picked.size}/$minPicks)."
            else "${picked.size} selected · up to $maxPicks.",
            color = Dim, modifier = Modifier.padding(horizontal = 16.dp))
        Spacer(Modifier.height(12.dp))
        // Bundle198 onboarding polish: pick progress bar +
        // removable selected chips, so picks stay visible
        // while searching for the next artist.
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            repeat(maxPicks) { i ->
                Box(Modifier.weight(1f).height(4.dp)
                    .clip(RoundedCornerShape(99.dp))
                    .background(if (i < picked.size) Color.White
                        else Highlight)
                    .testTag("onboarding_progress_$i"))
            }
        }
        if (picked.isNotEmpty()) {
            Spacer(Modifier.height(12.dp))
            Row(Modifier.fillMaxWidth()
                .padding(horizontal = 16.dp)
                .horizontalScroll(rememberScrollState())
                .testTag("onboarding_picked"),
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                picked.forEach { name ->
                    Row(Modifier.clip(RoundedCornerShape(99.dp))
                        .background(Color.White)
                        .clickable { picked = picked - name }
                        .padding(horizontal = 12.dp, vertical = 7.dp)
                        .testTag("onboarding_chip_$name"),
                        verticalAlignment = Alignment.CenterVertically) {
                        Text(name, color = Color.Black, fontSize = 13.sp,
                            fontWeight = FontWeight.Medium, maxLines = 1)
                        Spacer(Modifier.width(6.dp))
                        Icon(KubaiIcons.X, "Remove $name",
                            tint = Color.Black,
                            modifier = Modifier.size(14.dp))
                    }
                }
            }
        }
        Spacer(Modifier.height(16.dp))
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp)
            .clip(RoundedCornerShape(99.dp))
            .themisSurface(RoundedCornerShape(99.dp), Card,
                alpha = 0.62f, lighten = 0.22f)
            .padding(horizontal = 18.dp, vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Icon(KubaiIcons.Search, null, tint = Dim, modifier = Modifier.size(20.dp))
            Spacer(Modifier.width(10.dp))
            Box(Modifier.weight(1f)) {
                if (query.isEmpty()) Text("Search artists", color = Dim, fontSize = 16.sp)
                BasicTextField(query, { query = it }, singleLine = true,
                    modifier = Modifier.fillMaxWidth().testTag("onboarding_search"),
                    textStyle = TextStyle(color = Color.White, fontSize = 16.sp,
                        fontFamily = Figtree),
                    cursorBrush = SolidColor(Color.White))
            }
        }
        Spacer(Modifier.height(12.dp))
        if (status.isNotBlank()) Text(status, color = Dim,
            modifier = Modifier.padding(horizontal = 16.dp))
        LazyVerticalGrid(
            GridCells.Fixed(3),
            Modifier.weight(1f).fillMaxWidth().testTag("onboarding_grid"),
            contentPadding = PaddingValues(horizontal = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            gridItems(artists) { (name, image) ->
                val selected = name in picked
                Column(
                    Modifier.testTag("onboarding_artist_$name").clickable {
                        picked = when {
                            selected -> picked - name
                            picked.size >= maxPicks -> picked
                            else -> picked + name
                        }
                    },
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Box {
Cover(Api.mediaUrl(image), Modifier.size(96.dp), radius = 99, desc = name)
                        if (selected) {
                            // White badge accent (B Depth Dock): white ring +
                            // white check badge, no Material You colour.
                            Box(Modifier.size(96.dp).clip(CircleShape)
                                .border(2.dp, Color.White, CircleShape)
                                .background(Color.White.copy(alpha = 0.25f)))
                            Box(
                                Modifier.align(Alignment.BottomEnd).size(28.dp)
                                    .clip(CircleShape).background(Color.White),
                                Alignment.Center,
                            ) { Icon(KubaiIcons.Check, null, tint = Color.Black,
                                modifier = Modifier.size(18.dp)) }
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
                    saving = true
                    // A failed save must not silently drop the picks: stay
                    // here with a retry instead of landing on an unseeded
                    // home and re-onboarding next login.
                    if (save()) onDone()
                    else status = "Could not save your picks. Check your connection and try again."
                    saving = false
                }
            },
            enabled = picked.size >= minPicks && !saving,
            modifier = Modifier.fillMaxWidth()
                .padding(horizontal = 16.dp).height(54.dp)
                .testTag("onboarding_start"),
        ) { Text(if (saving) "Saving…" else "Start listening (${picked.size})") }
        TextButton(
            onClick = {
                scope.launch {
                    // Skip still tells the server (with country, no import)
                    // so onboarded flips and the picker does not return on
                    // the next login; never trap the user if it fails.
                    save(skip = picked.size < minPicks)
                    onDone()
                }
            },
            enabled = !saving,
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
        ) { Text("Skip for now") }
    }
}

// ---------------------------------------------------------------- main

sealed interface Dest {
    data class Artist(val name: String) : Dest
    data class Playlist(val id: String, val name: String) : Dest
    data class TrackList(val title: String, val tracks: List<Track>,
                         val searchable: Boolean = false) : Dest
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
    data object Downloads : Dest
    data object Notifications : Dest
    // Bundle187: profile drawer destinations.
    data object Settings : Dest
    data object Recents : Dest
    // Parity12 (0.4.6)
    data object Privacy : Dest
    data class Blend(val code: String = "") : Dest
    data class Collab(val code: String = "") : Dest
    data object Recs : Dest
    data object Accounts : Dest
    data object QuickActions : Dest
    data object DJ : Dest
    // Bundle178: Circle room (code = join deep link) + Blend
    // 25+25 playlist page. Blend(code) above stays the old
    // taste-compare entry until BLEND_ENABLED flips.
    data class Circle(val code: String = "") : Dest
    data class BlendPlaylist(val id: String) : Dest
    data class BlendInvite(val code: String = "") : Dest
}

class PlayerUi {
    var controller by mutableStateOf<MediaController?>(null)
    var queue by mutableStateOf<List<Track>>(emptyList())
    var index by mutableIntStateOf(-1)
    var playing by mutableStateOf(false)
    var position by mutableLongStateOf(0L)
    var duration by mutableLongStateOf(0L)
    var shuffle by mutableStateOf(false)
    var pendingHookMs by mutableLongStateOf(0L)
    var hookAppliedFor by mutableStateOf("")
    var repeat by mutableIntStateOf(Player.REPEAT_MODE_OFF)
    val current: Track? get() = queue.getOrNull(index)
    // Queue-refill context, pinned when a queue starts and NEVER
    // re-seeded from whatever refill track happens to be playing:
    // that drift is how a datfootdive queue jumped to unrelated
    // artists. Refill seeds from this artist / original seed only.
    var contextArtist: String = ""
    var contextSeedVideoId: String? = null
    var refillEnabled: Boolean = false
    // Bundle191: explicit artist shelf pinned (artist page
    // Play/Radio) vs FlowMix driving refill. Restore never pins.
    var contextPinned: Boolean = false
    var lastPrefetchAt: Long = 0L
    var refillInFlight: Boolean = false
    var queueGeneration: Int = 0
    var lastRefillEmptyAt: Long = 0L
    var lastRefillEmptyIndex: Int = -1
    // Session habits (this app session only, never persisted as
    // taste): songs/artists skipped are suppressed in refill,
    // artists liked/full-listened are boosted. A skip is negative.
    val sessionSkippedKeys = mutableSetOf<String>()
    val sessionSkippedArtists = mutableMapOf<String, Int>()
    val sessionPositiveArtists = mutableMapOf<String, Int>()
}

fun mediaItemOf(t: Track): MediaItem = MediaItem.Builder()
    .setMediaId(t.videoId ?: t.id)
    // Imported local files first, then downloaded songs from
    // disk (offline); everything else streams as before. A
    // local: id must never reach the server audio URL.
    .setUri(LocalImports.localFile(t.videoId)?.let { Uri.fromFile(it) }
        ?: Downloads.localFile(t.videoId)?.let { Uri.fromFile(it) }
        // A local song whose file is gone errors locally; its
        // id still never goes to the server.
        ?: if (LocalImports.isLocal(t.videoId))
            Uri.parse("file:///dev/null")
        else Uri.parse(Api.audioUrl(t.videoId ?: "")))
    .setMediaMetadata(
        MediaMetadata.Builder()
            .setTitle(t.title).setArtist(t.displayArtist).setAlbumTitle(t.album)
            // 1280 for lockscreen/full art; PlaybackService's
            // authenticated BitmapLoader fetches it with the session
            // cookie (default loader 401'd on /artwork).
            .setArtworkUri((LocalImports.coverUri(t.videoId)
                ?: t.art(1280))?.let { Uri.parse(it) })
            .setIsBrowsable(false).setIsPlayable(true)
            .setMediaType(MediaMetadata.MEDIA_TYPE_MUSIC)
            .setExtras(Bundle().apply { putString("track_json", t.toJson().toString()) })
            .build()
    )
    .build()

/** Compact play counts for the trending row: 950, 1.2K, 3.4M. */
fun fmtCount(n: Long): String = when {
    n >= 1_000_000 -> trimCount(n / 1_000_000.0) + "M"
    n >= 1_000 -> trimCount(n / 1_000.0) + "K"
    else -> n.toString()
}

private fun trimCount(v: Double): String {
    val s = String.format(java.util.Locale.US, "%.1f", v)
    return if (s.endsWith(".0")) s.dropLast(2) else s
}

fun fmtTime(ms: Long): String {
    if (ms <= 0) return "0:00"
    val s = ms / 1000
    return "%d:%02d".format(s / 60, s % 60)
}

/** Playlist-length total, approximate: "18h 43m", never the track
 *  clock's unbounded minutes ("1123:40", Excel Dec 26). */
fun fmtApproxDuration(ms: Long): String {
    val totalSec = ms / 1000
    val h = totalSec / 3600
    val m = (totalSec % 3600) / 60
    return when {
        h > 0 && m > 0 -> "${h}h ${m}m"
        h > 0 -> "${h}h"
        m > 0 -> "${m}m"
        else -> fmtTime(ms)
    }
}

/** Bundle192 Material transition key: the visible screen
 *  (tab, or pushed Dest + stack depth for direction). */
private data class ScreenKey(val dest: Dest?, val tab: String,
                             val depth: Int)

// Boot deferral windows (Win4): first paint gets me-revalidate +
// home + unread only. Everything else waits behind it instead of
// competing on a slow connection / old device. Cached state
// (liked ids, social gate, cold shelves) paints instantly, so
// the deferred fetches only reconcile, never reveal.
private const val BOOT_DEFER_SOCIAL_MS = 4_000L
private const val BOOT_DEFER_LIKED_MS = 3_000L

@Composable
fun MainScreen(me: JSONObject, forceSocialHidden: Boolean = false,
               openInboxSignal: Int = 0, chatProofDemo: Boolean = false,
               deepLink: ShareLinks.DeepLink? = null,
               deepLinkSignal: Int = 0,
               shortcutKind: String = "", shortcutSignal: Int = 0,
               onSwitchAccount: () -> Unit = {},
               onAddAccount: () -> Unit = {},
               onSignOut: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val userId = me.optStr("username").ifBlank { "personal" }
    // Explicit tab ids, never positions: Inbox appears between Library
    // and You only once social is revealed, shifting every index.
    var tab by remember { mutableStateOf("home") }
    var social by remember { mutableStateOf<SocialMe?>(null) }
    // Last good /social/me gate, persisted per account: Inbox stayed
    // hidden + profile showed the email handle on every cold launch
    // until the fetch landed, though the server said revealed.
    val gatePrefs = remember { ctx.getSharedPreferences("themis", Context.MODE_PRIVATE) }
    var cachedRevealed by remember(userId) {
        mutableStateOf(gatePrefs.getBoolean("social_revealed_$userId", false))
    }
    var unread by remember { mutableIntStateOf(0) }
    // New shares + new followers (NotificationCentre); the Inbox
    // badge counts messages + this, like iOS build 113.
    var notifExtra by remember { mutableIntStateOf(0) }
    // Per-sender unread captured BEFORE markRead so inbox rows can
    // badge each conversation; opening the inbox clears the tab badge.
    var inboxUnreadBySender by remember { mutableStateOf<Map<String, Int>>(emptyMap()) }
    var inboxThreadOpen by remember { mutableStateOf(false) }
    // Unread reveals Inbox (0.5.8): a message for an unrevealed
    // account used to be swallowed with no badge anywhere.
    val socialRevealed = chatProofDemo ||
        (!forceSocialHidden && ((social?.revealed ?: cachedRevealed) ||
            unread > 0 || notifExtra > 0))
    // Lifecycle truth for mark-read: only a RESUMED inbox is being
    // looked at. Backgrounded-on-inbox used to auto-mark-read.
    var resumed by remember { mutableStateOf(true) }
    var resumeSignal by remember { mutableIntStateOf(0) }
    DisposableEffect(ctx) {
        val act = ctx as? ComponentActivity
        val obs = object : DefaultLifecycleObserver {
            override fun onResume(owner: LifecycleOwner) {
                resumed = true; resumeSignal++
            }
            override fun onPause(owner: LifecycleOwner) { resumed = false }
        }
        act?.lifecycle?.addObserver(obs)
        onDispose { act?.lifecycle?.removeObserver(obs) }
    }
    val resumedNow by rememberUpdatedState(resumed)
    val tabNow by rememberUpdatedState(tab)
    LaunchedEffect(chatProofDemo) {
        if (chatProofDemo) { tab = "inbox"; unread = 4 }
    }
    LaunchedEffect(tab) { if (tab != "inbox") inboxThreadOpen = false }
    val chatProofDemoNow by rememberUpdatedState(chatProofDemo)
    // 10WH Win6: one deduped social poll, shared by the 15s loop
    // and resume. Was 6 requests/tick (unread + socialMe fetched by
    // the loop AND again inside NotificationCentre.poll) = 24/min,
    // and the loop ticked on in the background while the process
    // lived (music playing). Now 4/tick = 16/min foreground,
    // 0/min background (the 15-min WorkManager job still banners);
    // resume polls immediately instead of waiting out the tick.
    val pollMutex = remember { Mutex() }
    val firstPoll = remember { mutableStateOf(true) }
    val lastPollOkAt = remember { mutableLongStateOf(0L) }
    suspend fun pollSocialOnce() {
        pollMutex.withLock {
            // Coalesce loop tick vs resume: a poll that just
            // succeeded makes the other caller a no-op. A failed
            // poll (dropped connection) does not stamp, so resume
            // retries at once instead of waiting out the tick.
            if (System.currentTimeMillis() - lastPollOkAt.longValue < 5_000)
                return@withLock
            var anyOk = false
            // Unread FIRST (0.5.8): the badge used to wait behind
            // socialMe + centre polls (5 requests) and could lag
            // far past the 15s tick.
            val unreadRes = if (chatProofDemoNow) null
                else runCatching { Api.unread() }
            val info = unreadRes?.getOrNull()
            if (info != null) {
                anyOk = true
                // Read fresh state, not the composition-time val:
                // this effect outlives many recompositions.
                val revealedNow = chatProofDemoNow ||
                    (!forceSocialHidden && (social?.revealed ?: cachedRevealed))
                val prefs = ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
                when {
                    tabNow == "inbox" && revealedNow && resumedNow -> {
                        // Looking at the inbox (resumed): arrivals read.
                        // Snapshot per-sender counts before marking
                        // read, or conversation badges read zero.
                        inboxUnreadBySender = info.bySender
                        if (info.unread > 0) runCatching { Api.markRead() }
                        unread = 0
                        prefs.edit().putInt("inbox_last_unread", 0).apply()
                        clearInboxNotification(ctx)
                    }
                    revealedNow -> {
                        val prev = prefs.getInt("inbox_last_unread", 0)
                        unread = info.unread
                        // Advance the notified marker ONLY after a
                        // successful post: permission off used to burn
                        // the increase, so granting later never bannered
                        // the messages that arrived meanwhile.
                        val posted = if (info.unread > prev)
                            showInboxNotification(ctx, info) else true
                        if (info.unread == 0) clearInboxNotification(ctx)
                        if (posted) prefs.edit()
                            .putInt("inbox_last_unread", info.unread).apply()
                    }
                    else -> unread = info.unread
                }
            }
            // Reveal check, refreshed so following/interacting
            // elsewhere surfaces Inbox without an app restart.
            // Hidden until proven. Fetched before the centre poll
            // (was after it) so the gate never waits on recs.
            // Boot (PR4): unread alone is critical; social/me +
            // centre wait behind first paint on the first poll.
            if (firstPoll.value) {
                firstPoll.value = false
                delay(BOOT_DEFER_SOCIAL_MS)
            }
            val socialRes = runCatching { Api.socialMe() }
            socialRes.onSuccess {
                anyOk = true
                social = it
                cachedRevealed = it.revealed
                gatePrefs.edit()
                    .putBoolean("social_revealed_$userId", it.revealed)
                    .putString("social_handle_$userId", it.handle)
                    .apply()
            }
            if (!chatProofDemoNow) {
                // Prefetched Results: poll fetches only recs +
                // noteLikes itself. Rows discarded here, so skip
                // building them (huge recs payload, every tick).
                runCatching {
                    NotificationCentre.poll(ctx, bannerMessages = false,
                        prefetchedUnread = unreadRes,
                        prefetchedSocialMe = socialRes,
                        collectRows = false)
                }
                notifExtra = NotificationCentre.extraBadge
            }
            if (anyOk) lastPollOkAt.longValue =
                System.currentTimeMillis()
        }
    }
    LaunchedEffect(Unit) {
        while (true) {
            // Background gate: no requests while paused. Resume
            // polls immediately (below), so nothing waits a tick.
            if (resumedNow) pollSocialOnce()
            delay(15_000)
        }
    }
    LaunchedEffect(socialRevealed) {
        if (!socialRevealed && tab == "inbox") tab = "home"
    }
    // Resume = refresh now (badge within seconds of opening, not
    // up to a poll tick later), full deduped poll, coalesced with
    // a loop tick that just ran.
    LaunchedEffect(resumeSignal) {
        if (resumeSignal == 0 || chatProofDemo) return@LaunchedEffect
        pollSocialOnce()
    }
    // Opening Inbox marks read server-side and clears the badge +
    // notification. If markRead fails, the next poll restores the
    // server-truth count (and re-marks while the tab stays open).
    // Not keyed on resumeSignal: the resume poll above already
    // snapshots + marks read, this used to duplicate its unread.
    LaunchedEffect(tab, socialRevealed) {
        if (tab == "inbox" && socialRevealed && !chatProofDemo &&
            resumedNow) {
            // Snapshot per-sender counts before marking read, or the
            // conversation badges would always read zero.
            runCatching { Api.unread() }.onSuccess {
                inboxUnreadBySender = it.bySender
            }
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
    // Bundle187 profile drawer (avatar tap).
    var showProfileDrawer by remember { mutableStateOf(false) }
    // The full player and DJ are overlays over the live tab content:
    // a field focused underneath (search, chat composer, playlist
    // filter...) keeps focus, so its keyboard sat over the player
    // (Excel 2026-12-21; visible in the 0.5.11 proof shot, search
    // IME over NowPlaying). Neither overlay has a text field of its
    // own -- dismiss the IME and clear focus on open, every path
    // (mini-player tap, deep link). Dialogs opened FROM the player
    // (create playlist name) still raise the keyboard normally.
    val rootKeyboard = LocalSoftwareKeyboardController.current
    val rootFocusManager = LocalFocusManager.current
    LaunchedEffect(showPlayer, dest is Dest.DJ) {
        if (showPlayer || dest is Dest.DJ) {
            rootKeyboard?.hide()
            rootFocusManager.clearFocus()
        }
    }
    val player = remember { PlayerUi() }
    // iOS Connectivity.shared: live online/offline for the whole
    // app (Excel Dec 30: Android did not know, iPhone did).
    // Lane A banner + Lane C Connectivity reconciled: ONE state
    // source (Connectivity.kt), ONE pill below.
    LaunchedEffect(Unit) { Connectivity.start(ctx) }
    val isOffline by Connectivity.isOffline.collectAsState()
    val downloadRecords by Downloads.records.collectAsState()
    val downloadsActive = downloadRecords.any {
        it.status == DownloadStatus.QUEUED ||
            it.status == DownloadStatus.DOWNLOADING
    }
    val downloadsPaused = !downloadsActive && downloadRecords.any {
        it.status == DownloadStatus.PAUSED
    }
    // Failed-only queues show the pill too (iOS): a failure is
    // never silent, and Retry expanding then instantly closing
    // the pill was the reported blink.
    val downloadsFailed = !downloadsActive && !downloadsPaused &&
        downloadRecords.any { it.status == DownloadStatus.ERROR }
    // Failed-only pill dismissal (Excel 2026-12-19: "This thing
    // never leaves"; iOS parity): failed rows persist, so the pill
    // pinned itself above the mini-player forever. It now
    // auto-dismisses after 8s and swipes/X clears it, keyed to the
    // exact failed set so a NEW failure re-shows it. Failed rows
    // stay in Downloads for retry; active/paused never dismiss.
    val failedSignature = downloadRecords
        .filter { it.status == DownloadStatus.ERROR }
        .joinToString(",") { it.key }
    var dismissedFailedSignature by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(failedSignature, downloadsFailed) {
        if (downloadsFailed && failedSignature.isNotEmpty()) {
            kotlinx.coroutines.delay(8000)
            dismissedFailedSignature = failedSignature
        }
    }
    val showDownloadPill = (downloadsActive || downloadsPaused ||
        (downloadsFailed &&
            dismissedFailedSignature != failedSignature)) &&
        dest !is Dest.Downloads && !inboxThreadOpen
    // Hearts/own-artists seed from disk (owner-tagged: the
    // liked_ids mirror is global for PlaybackService, so only
    // seed when it belongs to this account) and reconcile with
    // the deferred fetch below. A huge account's full likes
    // payload no longer competes with first paint, and hearts
    // are right from the first frame instead of popping in.
    var likedIds by remember(userId) {
        mutableStateOf(
            if (gatePrefs.getString("liked_ids_user", null) == userId)
                gatePrefs.getStringSet("liked_ids", emptySet())
                    ?.toSet() ?: emptySet()
            else emptySet())
    }
    var ownArtists by remember(userId) {
        mutableStateOf(
            gatePrefs.getStringSet("own_artists_$userId", emptySet())
                ?.toSet() ?: emptySet())
    }
    var toast by remember { mutableStateOf("") }
    var showYtPrompt by remember { mutableStateOf(false) }
    var showYouTube by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        val prefs = ctx.getSharedPreferences("themis", android.content.Context.MODE_PRIVATE)
        if (!prefs.getBoolean("yt_prompted", false) &&
            !OnDeviceResolver.hasAuthCookies()) {
            showYtPrompt = true
            prefs.edit().putBoolean("yt_prompted", true).apply()
        }
    }
    if (showYtPrompt) {
        Dialog(onDismissRequest = { showYtPrompt = false }) {
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(CardRaised).padding(0.dp).padding(22.dp)) {
                Text("Connect YouTube", color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(8.dp))
                Text("Fewer songs fail to start.",
                    color = Dim, fontSize = 14.sp)
                Spacer(Modifier.height(18.dp))
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                    TextButton(onClick = { showYtPrompt = false }) { Text("Later", color = Dim) }
                    Spacer(Modifier.width(8.dp))
                    Button(onClick = {
                        showYtPrompt = false
                        showYouTube = true
                    }, colors = androidx.compose.material3.ButtonDefaults.buttonColors(
                        containerColor = Color.White, contentColor = Color.Black)) { Text("Sign in") }
                }
            }
        }
    }

    // POST_NOTIFICATIONS (Android 13+): without it the media
    // notification is hidden and background playback looks dead.
    // Asked-flag is written in the RESULT callback, never before
    // launch: writing it first burned the one ask when the prompt was
    // dismissed/auto-denied, and the app could never ask again. The
    // v2 key also un-burns everyone the old code already burned --
    // they get one fresh ask after sign-in. MainScreen only composes
    // signed-in, so this prompt is after sign-in by construction;
    // the short delay keeps it clear of the first-frame/splash churn.
    val notifLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) {
        ctx.getSharedPreferences("themis", Context.MODE_PRIVATE).edit()
            .putBoolean("notif_asked_v2", true).apply()
    }
    var notifPromptLaunched by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        val prefs = ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
        if (Build.VERSION.SDK_INT >= 33 && !notifPromptLaunched &&
            !prefs.getBoolean("notif_asked_v2", false) &&
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS)
            != PackageManager.PERMISSION_GRANTED
        ) {
            delay(900)
            notifPromptLaunched = true
            notifLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }

    LaunchedEffect(Unit) {
        // applicationContext: activity relaunch/recreate must not kill
        // the controller binding (Service not registered crash).
        val appCtx = ctx.applicationContext
        val token = SessionToken(appCtx, ComponentName(appCtx, PlaybackService::class.java))
        val future = MediaController.Builder(appCtx, token).buildAsync()
        future.addListener({
            runCatching {
                val c = future.get()
                player.controller = c
                // Resume parity: service died with the process but a
                // last queue is saved -- reload it PAUSED at the
                // saved index/position so the mini-player shows the
                // now-playing track and one tap resumes. Never
                // autoplay on open.
                if (c.mediaItemCount == 0) {
                    NowPlayingWidget.restoreSaved(appCtx, c, play = false)
                    // Cold start is PAUSED, always (bundle182):
                    // restoreSaved already pauses; assert it here
                    // so no future restore path can autoplay.
                    c.pause()
                    Api.logProof("cold restore paused " +
                        "playWhenReady=${c.playWhenReady} " +
                        "n=${c.mediaItemCount}")
                }
            }
        }, MoreExecutors.directExecutor())
    }
    var likedFirstRun by remember { mutableStateOf(true) }
    LaunchedEffect(userId) {
        // Deferred reconcile: disk seed above already painted
        // hearts; likes+library only correct drift. Keyed by
        // userId so an account switch reconciles the new
        // account instead of keeping the old hearts.
        if (likedFirstRun) {
            likedFirstRun = false
            delay(BOOT_DEFER_LIKED_MS)
        }
        runCatching {
            val liked = Api.likedTracks()
            likedIds = liked.mapNotNull { it.videoId }.toSet()
            // Bundle203: mirror for the notification heart.
            ctx.getSharedPreferences("themis",
                android.content.Context.MODE_PRIVATE).edit()
                .putStringSet("liked_ids", likedIds)
                .putString("liked_ids_user", userId).apply()
            val follows = runCatching {
                val f = Api.get("library").optJSONArray("follows")
                buildSet {
                    if (f != null) for (i in 0 until f.length()) {
                        val o = f.optJSONObject(i)
                        val n = cleanArtistName(o?.optStr("name") ?: f.optStr(i))
                        if (n.isNotBlank()) add(n)
                    }
                }
            }.getOrDefault(emptySet())
            ownArtists = liked.map { it.displayArtist }.filter { it.isNotBlank() }.toSet() + follows
            gatePrefs.edit()
                .putStringSet("own_artists_$userId", ownArtists).apply()
        }
    }


    /** Queue refill, pinned to the context the queue started in.
     *  Rules (datfootdive -> Strei bug): refill ONLY when upcoming
     *  runs low (<=5), seed artistRadio for the ORIGINAL context
     *  artist before any generic radio, generic flow only if that
     *  comes back short and seeded from the ORIGINAL seed track --
     *  never from the currently playing refill track, so the queue
     *  cannot drift artist to artist. Empty/Unknown-artist tracks
     *  are rejected (Api filters, re-checked here). Server radio is
     *  coherent-only/short now, so a short/empty radio falls back
     *  to artistRadio again with a lean exclude list. */
    fun maybeRefillQueue(forceSeed: Track? = null) {
        // Bundle 184: Circle guest = host queue only, no refill/
        // FlowMix on this phone (guest queue diverged from room).
        if (CircleSession.room?.let { !it.isHost } == true) return
        // A local import never seeds catalogue refill.
        if (LocalImports.isLocal(forceSeed?.videoId) ||
            LocalImports.isLocal(player.contextSeedVideoId)) return
        if (player.refillInFlight) return
        // FlowMix off = no refill (bundle191 visible toggle).
        if (!Api.flowMixOn) return
        if (forceSeed == null && !player.refillEnabled) return
        if (player.index < 0 || player.queue.isEmpty()) return
        val upcoming = player.queue.size - 1 - player.index
        // Bundle195 FlowMix unify (iOS parity): refill when
        // fewer than 10 upcoming remain (was <=3, which could
        // land the next track after the AutoMix prefetch
        // window on short tracks). APPEND to the tail -- the
        // existing upcoming list is never cleared or reordered.
        // Like/full-listen (forceSeed) may append a small seeded
        // batch even above the horizon. FlowMix OFF = no
        // refill at all (gate above, both platforms).
        if (forceSeed == null && upcoming >= 10) return
        // Empty refill: back off instead of hammering every poll.
        if (forceSeed == null && player.index == player.lastRefillEmptyIndex &&
            System.currentTimeMillis() - player.lastRefillEmptyAt < 30_000) return
        val generation = player.queueGeneration
        val contextArtist = forceSeed?.displayArtist
            ?.takeIf { isUsableArtistName(it) } ?: player.contextArtist
        val seedVideoId = forceSeed?.videoId ?: player.contextSeedVideoId
        if (!isUsableArtistName(contextArtist) && seedVideoId.isNullOrBlank()) return
        player.refillInFlight = true
        scope.launch {
            var appended = 0
            // Detached fetch + timed await: OkHttp execute() ignores
            // coroutine cancellation, so a plain withTimeoutOrNull
            // would still wait out the socket. This returns on time.
            suspend fun fetchTracks(
                block: suspend () -> List<Track>,
            ): List<Track> {
                val deferred = scope.async {
                    runCatching { block() }.getOrDefault(emptyList())
                }
                return withTimeoutOrNull(20_000) { deferred.await() }
                    ?: emptyList()
            }
            try {
                val inQueue = player.queue.mapNotNull { it.videoId }.toSet()
                // Algo gate seed: the current song (BPM-close to
                // current first), falling back to the queue seed.
                val seedTrack = forceSeed ?: player.current
                    ?: player.queue.firstOrNull { it.videoId == seedVideoId }
                // Diversity cap: at most 3 tracks per artist in the
                // upcoming horizon (counting what is already queued).
                val upcomingArtists = player.queue.drop(player.index + 1).take(10)
                    .groupingBy { it.displayArtist.lowercase() }.eachCount()
                    .toMutableMap()
                // Algo 8-15 context for this refill (see Api.algoScore
                // for 8/9/14/15; 10/12/13 need local state here).
                val recent7d = loadRecent7d(ctx)
                val nowEpoch = System.currentTimeMillis() / 1000.0
                fun recentSong(t: Track): Boolean =
                    (t.lastPlayedAt?.let { nowEpoch - it in 0.0..(7.0 * 24 * 3600) }
                        == true) || !recent7d[songKeyOf(t)].isNullOrEmpty()
                fun recentArtistCount(t: Track): Int =
                    recent7d["artist:${t.displayArtist.lowercase()}"]?.size ?: 0
                fun isFamiliar(t: Track): Boolean =
                    t.displayArtist.equals(contextArtist, true) ||
                        t.familiar == true || (t.playCount ?: 0) > 0 ||
                        recentArtistCount(t) > 0 ||
                        (player.sessionPositiveArtists[t.displayArtist.lowercase()] ?: 0) > 0 ||
                        ownArtists.any { it.equals(t.displayArtist, true) } ||
                        (t.videoId != null && t.videoId in likedIds)
                // Starvation fallback (jutsu dead-end): an artist
                // with no similar-artist evidence refills ONLY their
                // own catalogue; when all of it is recent-7d the
                // recent rule rejected every row, refill added zero
                // forever and the track ended with no next. Same-
                // artist recent rows relax ONLY in the starvation
                // pass below. Strangers/derivatives never relax
                // (algoScore still gates them).
                fun freshOf(candidates: List<Track>, taken: Set<String>,
                            allowRecentSameArtist: Boolean = false): List<Track> =
                    candidates.filter {
                        it.playable && isUsableArtistName(it.displayArtist) &&
                            it.videoId !in inQueue && it.videoId !in taken &&
                            it.videoId != player.current?.videoId &&
                            // 12: same song in last 7d never refills
                            // (starvation pass: same artist only).
                            // 13: artist 8+ plays in 7d fatigued out
                            // unless it is the pinned context artist.
                            !(recentSong(it) && !(allowRecentSameArtist &&
                                it.displayArtist.equals(contextArtist, true))) &&
                            !(recentArtistCount(it) >= 8 &&
                                !it.displayArtist.equals(contextArtist, true)) &&
                            // Session habits: a skipped song never
                            // re-enters this session; an artist
                            // skipped 2+ times is suppressed (unless
                            // it is the seed artist the user chose).
                            songKeyOf(it) !in player.sessionSkippedKeys &&
                            !((player.sessionSkippedArtists[it.displayArtist.lowercase()] ?: 0) >= 2 &&
                                !it.displayArtist.equals(contextArtist, true))
                    }.distinctBy { it.videoId }
                        .distinctBy { songKeyOf(it) }
                        .mapNotNull { t ->
                            algoScore(seedTrack, contextArtist, t)
                                ?.let { score ->
                                    // Session-positive artists rank first;
                                    // 13 fatigue sinks repeat artists.
                                    val boost = (player.sessionPositiveArtists[
                                        t.displayArtist.lowercase()] ?: 0) * 25 -
                                        maxOf(0, recentArtistCount(t) - 2) * 8
                                    t to score + boost
                                }
                        }
                        .sortedByDescending { it.second }
                        .map { it.first }
                        .filter { t ->
                            val a = t.displayArtist.lowercase()
                            val n = upcomingArtists[a] ?: 0
                            if (n >= 3) false
                            else { upcomingArtists[a] = n + 1; true }
                        }
                val fresh = mutableListOf<Track>()
                var artistCandidates: List<Track> = emptyList()
                var artistCount = 0
                var flowCount = 0
                // Bundle191 FlowMix reachable: with no artist
                // shelf pinned, FlowMix (same-feel flow) drives
                // first and artist radio is the fallback -- the
                // old order always derived context from the seed
                // track, so flow only ran when radio came short.
                if (!player.contextPinned && forceSeed == null &&
                    !seedVideoId.isNullOrBlank()) {
                    val flow = fetchTracks {
                        Api.flow(seedVideoId, userId, inQueue.toList())
                    }
                    val add = freshOf(flow, emptySet())
                    flowCount = add.size
                    fresh += add
                }
                // 1) Artist context: pinned shelf wins; otherwise
                // fallback behind FlowMix.
                if (fresh.size < 10 && isUsableArtistName(contextArtist)) {
                    val radio = fetchTracks {
                        Api.artistRadio(contextArtist, userId, inQueue.toList())
                    }
                    artistCandidates = radio
                    val add = freshOf(radio, emptySet())
                    artistCount = add.size
                    fresh += add
                }
                // 2) Short/empty artist radio: generic flow, seeded
                //    from the original track only (no drift).
                if (fresh.size < 10 && !seedVideoId.isNullOrBlank()) {
                    val flow = fetchTracks {
                        Api.flow(seedVideoId, userId,
                            inQueue.toList() + fresh.mapNotNull { it.videoId })
                    }
                    val add = freshOf(flow, fresh.mapNotNull { it.videoId }.toSet())
                    flowCount = add.size
                    fresh += add
                }
                // 3) Radio still empty/short (coherent-only server):
                //    artistRadio fallback with a lean exclude (the
                //    full queue exclude can starve the server);
                //    client-side dedupe still guards the queue.
                if (fresh.size < 10 && isUsableArtistName(contextArtist)) {
                    val leanExclude = player.queue.drop(player.index)
                        .mapNotNull { it.videoId }
                    val retry = fetchTracks {
                        Api.artistRadio(contextArtist, userId, leanExclude)
                    }
                    artistCandidates = artistCandidates + retry
                    val add = freshOf(retry, fresh.mapNotNull { it.videoId }.toSet())
                    artistCount += add.size
                    fresh += add
                }
                // Starvation pass: every source came back rejected
                // and the queue is about to run out -- admit the
                // context artist's own recent tracks rather than
                // dead-ending playback at the track end.
                if (fresh.isEmpty() && upcoming <= 1 &&
                    artistCandidates.isNotEmpty()) {
                    val add = freshOf(artistCandidates, emptySet(),
                        allowRecentSameArtist = true)
                    if (add.isNotEmpty()) {
                        artistCount += add.size
                        fresh += add
                        Api.logProof("refill starvation fallback " +
                            "admitted=${add.size} context=$contextArtist")
                    }
                }
                // Horizon 10: fill upcoming to 10. A forced
                // like/full-listen append still lands a small
                // seeded batch (max 3 beyond the horizon).
                val room = if (forceSeed != null) maxOf(3, 10 - upcoming)
                    else maxOf(0, 10 - upcoming)
                // 10 familiar 70/30 across the horizon: count what
                // is already upcoming, fill this batch to ~70%
                // familiar / 30% discovery, interleaved F,F,D. A
                // short bucket fills from the other (no starving).
                val alreadyFamiliar = player.queue.drop(player.index + 1)
                    .take(10).count { isFamiliar(it) }
                val desiredFamiliar = Math.round((upcoming + room) * 0.7).toInt()
                val familiarTarget = (desiredFamiliar - alreadyFamiliar)
                    .coerceIn(0, room)
                val familiarPool = fresh.filter { isFamiliar(it) }.toMutableList()
                val discoveryPool = fresh.filter { !isFamiliar(it) }.toMutableList()
                val pickedFamiliar = mutableListOf<Track>()
                val pickedDiscovery = mutableListOf<Track>()
                while (pickedFamiliar.size < familiarTarget &&
                    familiarPool.isNotEmpty()) {
                    pickedFamiliar += familiarPool.removeAt(0)
                }
                while (pickedFamiliar.size + pickedDiscovery.size < room &&
                    discoveryPool.isNotEmpty()) {
                    pickedDiscovery += discoveryPool.removeAt(0)
                }
                while (pickedFamiliar.size + pickedDiscovery.size < room &&
                    familiarPool.isNotEmpty()) {
                    pickedFamiliar += familiarPool.removeAt(0)
                }
                val toAppend = mutableListOf<Track>()
                var fi = 0; var di = 0
                while (fi < pickedFamiliar.size || di < pickedDiscovery.size) {
                    repeat(2) {
                        if (fi < pickedFamiliar.size) toAppend += pickedFamiliar[fi++]
                    }
                    if (di < pickedDiscovery.size) toAppend += pickedDiscovery[di++]
                }
                // Artist spacing: no artist repeats within 3
                // other songs across the queue tail into this
                // recommended batch.
                val spacedAppend = spaceArtists(toAppend,
                    player.queue.takeLast(3)
                        .map { it.displayArtist })
                toAppend.clear(); toAppend += spacedAppend
                Api.logProof(
                    "familiar70/30 familiar=${pickedFamiliar.size} " +
                        "discovery=${pickedDiscovery.size} room=$room")
                // Stale guard: a new queue started while we fetched;
                // never append the old context into it.
                if (toAppend.isNotEmpty() && generation == player.queueGeneration &&
                    (player.queue.any { it.videoId == seedVideoId } ||
                        player.queue.any { it.videoId == player.contextSeedVideoId })) {
                    var landed = false
                    withContext(Dispatchers.Main) {
                        // Recheck on Main: a new queue started after
                        // the check above must not receive old rows.
                        if (generation == player.queueGeneration) {
                            player.queue = player.queue + toAppend
                            player.controller?.addMediaItems(
                                toAppend.map { mediaItemOf(it) })
                            landed = true
                            // Bundle197: refill may have just
                            // supplied the next track -- warm
                            // current + next lyrics now, not
                            // on the lyrics tap.
                            LyricsCache.prefetchIn(scope,
                                player.queue.drop(
                                    player.index.coerceAtLeast(0)))
                        }
                    }
                    appended = if (landed) toAppend.size else 0
                    Api.logProof(
                        "refill horizon10 context=$contextArtist artistRadio=$artistCount " +
                            "flow=$flowCount appended=$appended queue=${player.queue.size} " +
                            "force=${forceSeed?.videoId}")
                } else if (generation == player.queueGeneration) {
                    player.lastRefillEmptyAt = System.currentTimeMillis()
                    player.lastRefillEmptyIndex = player.index
                    Api.logProof(
                        "refill empty context=$contextArtist " +
                            "artistRadio=$artistCount flow=$flowCount")
                }
            } finally {
                player.refillInFlight = false
                // A queue started mid-fetch may already be low.
                if (generation != player.queueGeneration) maybeRefillQueue()
            }
        }
    }

    // Poll the controller: position, index, queue truth from the service.
    // Lane C: a Player.Listener syncs play/pause instantly
    // (notification/lockscreen taps included), so the poll
    // can slow to 2s while paused instead of waking the root
    // 2x/s forever. Playing keeps 500ms (position, duration
    // cap, ended-at-tail all need it).
    LaunchedEffect(player.controller) {
        val c = player.controller ?: return@LaunchedEffect
        val syncListener = object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (player.playing != isPlaying)
                    player.playing = isPlaying
            }
        }
        c.addListener(syncListener)
        var lastId: String? = null
        var lastPos = 0L
        var lastTrack: Track? = null
        var lastRawPos = 0L
        var lastLimit = 0L
        var session = 0
        var reportedSession = -1
        var lastCapAt = 0L
        // One completion event per play session: full_listen at
        // >=85%, skip (negative) when advanced early. Full listen
        // also triggers a seeded refill append + session boost.
        fun reportCompletion(prev: Track, pos: Long, limit: Long, source: String) {
            if (reportedSession == session) return
            reportedSession = session
            recordRecent7d(ctx, prev)
            when {
                limit > 0 && pos >= limit * 85 / 100 -> {
                    Api.event(prev, "full_listen", pos, source)
                    val a = prev.displayArtist.lowercase()
                    player.sessionPositiveArtists[a] =
                        (player.sessionPositiveArtists[a] ?: 0) + 1
                    Api.logProof("full_listen id=${prev.videoId} ms=$pos source=$source")
                    maybeRefillQueue(forceSeed = prev)
                }
                pos < 30_000 || (limit > 0 && pos < limit / 2) -> {
                    Api.event(prev, "skip", pos, source)
                    player.sessionSkippedKeys += songKeyOf(prev)
                    val a = prev.displayArtist.lowercase()
                    player.sessionSkippedArtists[a] =
                        (player.sessionSkippedArtists[a] ?: 0) + 1
                    Api.logProof("skip negative id=${prev.videoId} ms=$pos source=$source")
                }
                else -> Api.logProof("partial id=${prev.videoId} ms=$pos source=$source")
            }
        }
        try {
        while (true) {
            if (player.playing != c.isPlaying)
                player.playing = c.isPlaying
            // No fake progress: until audio actually plays, position
            // reads 0:00 (Discover hook used to show 0:50 pre-play).
            val pendingResume = ResumeSeekState.pending
            player.position = when {
                // Restore seek pending: show where the song
                // actually resumes, not a frozen 0:00 (0.5.21).
                pendingResume != null &&
                    pendingResume.id == c.currentMediaItem?.mediaId &&
                    c.currentPosition <
                        pendingResume.targetPosMs - 5_000 ->
                    pendingResume.targetPosMs
                c.isPlaying || c.playbackState == Player.STATE_READY && c.currentPosition > 0 && lastPos > 0 ->
                    c.currentPosition.coerceAtLeast(0)
                c.isPlaying -> c.currentPosition
                else -> 0L
            }
            if (c.isPlaying && player.pendingHookMs > 0) {
                val id = c.currentMediaItem?.mediaId ?: ""
                if (id.isNotBlank() && player.hookAppliedFor != id &&
                    c.currentPosition < player.pendingHookMs) {
                    player.hookAppliedFor = id
                    c.seekTo(c.currentMediaItemIndex, player.pendingHookMs)
                }
                player.pendingHookMs = 0L
            }
            // Extra-duration cap: catalogue duration is truth; a stream
            // reporting longer (silence/ads tail) never extends the song.
            val streamDur = c.duration.takeIf { it > 0 } ?: 0L
            val catDur = player.current?.durationMs ?: 0L
            // Catalogue only: missing catalogue = 0:00 total until
            // the server confirm lands; stream length (extra
            // duration) is never shown.
            // Catalogue only, full stop (0.3.9): stream length
            // never shrinks/grows the total. min(stream, cat) was
            // still measuring the stream. End pattern copied from
            // SimpMusic/Auvalys (STATE_ENDED advances); catalogue
            // cap below ends a stream that runs long.
            player.duration = if (catDur >= 15_000) catDur else 0L
            if (player.duration > 0 && player.position > player.duration)
                player.position = player.duration
            // Extra-duration tail (Cross 4:06 stream vs 2:47 song):
            // at the catalogue end, move on -- the tail never plays.
            // Repeat-one restarts THIS track at the cap (it used to
            // seek next / pause, breaking repeat-one); repeat-all
            // wraps; off pauses at the end of the queue.
            if (!AutoMixState.active &&
                catDur >= 15_000 && streamDur > catDur + 3_000 && c.isPlaying &&
                c.currentPosition >= catDur - 250 &&
                System.currentTimeMillis() - lastCapAt > 2_000) {
                lastCapAt = System.currentTimeMillis()
                Api.logProof("duration cap end cat=$catDur stream=$streamDur " +
                    "repeat=${c.repeatMode} id=${c.currentMediaItem?.mediaId}")
                player.current?.let { reportCompletion(it, catDur, catDur, "natural_end") }
                when {
                    c.repeatMode == Player.REPEAT_MODE_ONE -> {
                        session++; lastRawPos = 0L
                        c.seekTo(c.currentMediaItemIndex, 0L); c.play()
                    }
                    c.hasNextMediaItem() -> c.seekToNextMediaItem()
                    c.repeatMode == Player.REPEAT_MODE_ALL && c.mediaItemCount > 0 -> {
                        c.seekTo(0, 0L); c.play()
                    }
                    else -> c.pause()
                }
            }
            if (player.shuffle != c.shuffleModeEnabled)
                player.shuffle = c.shuffleModeEnabled
            if (player.repeat != c.repeatMode)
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
                if (rebuilt.isNotEmpty()) {
                    player.queue = rebuilt
                    // Cold rebuild (process death / activity
                    // recreate): re-pin the refill context the
                    // queue started with, or refill stays off
                    // forever. Mid-session rebuilds already
                    // have a pin and are untouched. Queues
                    // saved by older builds have no pin: seed
                    // from the current artist, except an
                    // all-downloads queue (offline exact list,
                    // refill would append network radio).
                    if (player.contextSeedVideoId == null) {
                        val prefs = ctx.getSharedPreferences(
                            "themis", Context.MODE_PRIVATE)
                        val cur = rebuilt.getOrNull(idx)
                        player.contextArtist =
                            prefs.getString("refill_artist", null)
                                ?.takeIf { isUsableArtistName(it) }
                                ?: cur?.displayArtist
                                    ?.takeIf {
                                        isUsableArtistName(it) }
                                ?: ""
                        player.contextSeedVideoId =
                            prefs.getString("refill_seed", null)
                                ?: cur?.videoId
                        player.refillEnabled =
                            if (prefs.contains("refill_enabled"))
                                prefs.getBoolean(
                                    "refill_enabled", true)
                            else rebuilt.any {
                                !Downloads.isDownloaded(it.videoId) }
                        player.contextPinned = false
                        Api.logProof("refill context restored " +
                            "enabled=${player.refillEnabled} " +
                            "artist=${player.contextArtist}")
                    }
                }
            }
            maybeRefillQueue()
            val curId = c.currentMediaItem?.mediaId
            val rawPos = c.currentPosition.coerceAtLeast(0)
            val limitNow = if (catDur > 0) catDur else streamDur
            // Repeat-one natural wrap: same id, position fell from
            // near the end to near 0 = a full listen of last session.
            if (curId != null && curId == lastId && lastTrack != null &&
                c.repeatMode == Player.REPEAT_MODE_ONE &&
                System.currentTimeMillis() - lastCapAt > 3_000 &&
                lastLimit > 0 && lastRawPos >= lastLimit * 85 / 100 &&
                rawPos < 10_000 && rawPos < lastRawPos - 5_000) {
                reportCompletion(lastTrack!!, lastRawPos, lastLimit, "natural_end")
                session++
                lastRawPos = rawPos
            }
            if (curId != null && curId != lastId) {
                // Previous track ended/was skipped: report it once
                // with its last observed position before switching.
                if (lastTrack != null && lastId != null)
                    reportCompletion(lastTrack!!, lastRawPos, lastLimit, "user")
                session++
                player.current?.let { Api.event(it, "play", 0) }
                lastId = curId
                lastRawPos = 0L
            }
            // Last track played out (no next item to transition to).
            if (c.playbackState == Player.STATE_ENDED && lastTrack != null &&
                curId == lastId) {
                reportCompletion(lastTrack!!,
                    if (lastLimit > 0) lastLimit else lastRawPos,
                    lastLimit, "natural_end")
            }
            // Ended-at-tail recovery: refill appended a next item
            // after ExoPlayer already ended (it never auto-advances
            // out of STATE_ENDED). Intent still on (playWhenReady,
            // repeat off) = advance now, no tap needed.
            if (c.playbackState == Player.STATE_ENDED &&
                c.hasNextMediaItem() && c.playWhenReady &&
                c.repeatMode == Player.REPEAT_MODE_OFF) {
                Api.logProof("ended-at-tail advance to appended next")
                c.seekToNextMediaItem()
                c.prepare()
                c.play()
            }
            if (player.current != null) lastTrack = player.current
            if (curId == lastId) lastRawPos = rawPos
            if (limitNow > 0) lastLimit = limitNow
            lastPos = player.position
            // Bundle195 AutoMix: the real dual-deck crossfade
            // lives in PlaybackService (second ExoPlayer,
            // equal-power, session swap). The old 6s volume
            // dip is gone. This poll only keeps the next-track
            // resolve warm from end-75s, retrying every 15s so
            // a failed resolve never poisons the blend.
            run {
                val audioEnd = when {
                    catDur >= 15_000 && streamDur > 0 ->
                        minOf(catDur, streamDur)
                    catDur >= 15_000 -> catDur
                    else -> streamDur
                }
                val nextId = player.queue
                    .getOrNull(player.index + 1)?.videoId
                if (Api.autoMixOn && c.isPlaying && audioEnd > 30_000 &&
                    nextId != null && c.repeatMode != Player.REPEAT_MODE_ONE) {
                    val remain = audioEnd - rawPos
                    if (remain in 1..75_000 &&
                        System.currentTimeMillis() -
                            player.lastPrefetchAt > 15_000) {
                        player.lastPrefetchAt =
                            System.currentTimeMillis()
                        if (!Downloads.isDownloaded(nextId) &&
                            !LocalImports.isLocal(nextId))
                            Api.prepare(nextId)
                    }
                }
            }
            // Paused/idle: position is frozen and the listener
            // above syncs play state, so tick at 2s. Buffering
            // toward play keeps 500ms.
            delay(
                if (c.isPlaying ||
                    c.playbackState == Player.STATE_BUFFERING
                ) 500 else 2_000,
            )
        }
        } finally {
            c.removeListener(syncListener)
        }
    }

    fun playQueue(tracks: List<Track>, start: Int, appendFlow: Boolean = true,
                  startPositionMs: Long = 0L, contextArtist: String? = null,
                  fromDj: Boolean = false) {
        // MediaController is main-thread only. Callers resume from
        // IO coroutines (Discover resolve, deeplink search, note
        // tap) -- marshal generally here, never crash playback.
        if (Looper.myLooper() != Looper.getMainLooper()) {
            scope.launch(Dispatchers.Main) {
                playQueue(tracks, start, appendFlow, startPositionMs,
                    contextArtist, fromDj)
            }
            return
        }
        val playable = tracks.filter { it.playable }
        if (playable.isEmpty()) { toast = "Nothing playable there."; return }
        val startTrack = tracks.getOrNull(start)
        val startIdx = playable.indexOfFirst { it.videoId == startTrack?.videoId }
            .takeIf { it >= 0 } ?: 0
        val c = player.controller
        if (c == null) { toast = "Player is still starting…"; return }
        // Excel 2026-12-23: an explicit play outside DJ (search,
        // library, album, playlist, Discover, liked -- every
        // non-DJ playQueue caller) ENDS the DJ session: pill/
        // wave clear, set commentary disarms, voice stops, talk
        // state resets. DJ's own cold entry passes fromDj; DJ
        // next/Switch/set advance seek within the queue and
        // never call playQueue, so they never end it.
        if (!fromDj && ThemisFlags.DJ_ENABLED) DjSession.endSession()
        player.queue = playable
        player.index = startIdx
        // Pin the refill context to THIS queue's artist/seed. An
        // explicit context (artist page Play/Radio) wins; otherwise
        // the seed track's artist, else the queue's dominant artist.
        player.queueGeneration++
        val seedTrack = playable[startIdx]
        // Local queue = the imported list itself; refill stays
        // off so playback never jumps from a file on this phone
        // to catalogue songs unasked.
        // FlowMix on/off is read live in maybeRefillQueue, so
        // toggling it in Settings mid-queue works both ways;
        // refillEnabled only records this queue may refill.
        player.refillEnabled = appendFlow &&
            !LocalImports.isLocal(seedTrack.videoId)
        player.contextPinned = isUsableArtistName(contextArtist)
        player.lastRefillEmptyAt = 0L
        player.lastRefillEmptyIndex = -1
        player.contextSeedVideoId = seedTrack.videoId
        player.contextArtist = when {
            isUsableArtistName(contextArtist) -> cleanArtistName(contextArtist)
            isUsableArtistName(seedTrack.displayArtist) -> seedTrack.displayArtist
            else -> playable.map { it.displayArtist }
                .filter { isUsableArtistName(it) }
                .groupingBy { it }.eachCount()
                .maxByOrNull { it.value }?.key ?: ""
        }
        // Persist the refill context beside the saved queue:
        // after process death the queue restores but this pin
        // used to die with the process, so a restored queue
        // never refilled and dead-ended at its last track.
        ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
            .edit()
            .putBoolean("refill_enabled", player.refillEnabled)
            .putString("refill_artist", player.contextArtist)
            .putString("refill_seed", player.contextSeedVideoId)
            .apply()
        // Discover hook: start at 0 and seek only once audio is
        // actually playing. Seeking a progressive m4a to 0:50 before
        // prepare stalls/errors on phone — track never played and
        // progress showed a fake 0:50. Position resets to 0 here.
        player.position = 0L
        player.duration = 0L
        player.pendingHookMs = startPositionMs
        player.hookAppliedFor = ""
        playable.getOrNull(startIdx)?.videoId
            ?.takeUnless { Downloads.isDownloaded(it) ||
                LocalImports.isLocal(it) }
            ?.let { Api.prepare(it) }
        // Explicit-tap claim (0.5.21): registered before the item
        // swap so the service tells this tap from an auto-advance;
        // other-audio-at-tap sampled while we are not sounding.
        // play() before prepare() requests audio focus BEFORE the
        // resolve starts (activate-before-resolve parity), and the
        // claim stays fresh while the cold load is in flight.
        val musicActiveAtTap = runCatching {
            ctx.getSystemService(AudioManager::class.java)
                ?.isMusicActive == true
        }.getOrDefault(false) && !player.playing
        ExplicitClaimState.register(seedTrack.videoId,
            musicActiveAtTap, System.currentTimeMillis())
        c.setMediaItems(playable.map { mediaItemOf(it) }, startIdx, 0L)
        c.play()
        c.prepare()
        playable.getOrNull(startIdx + 1)?.videoId
            ?.takeUnless { Downloads.isDownloaded(it) ||
                LocalImports.isLocal(it) }
            ?.let { Api.prepare(it) }
        Api.logProof("playQueue n=${playable.size} start=$startIdx id=${playable[startIdx].videoId}")
        // Bundle197: warm current + next lyrics at play
        // time (memory + disk), so the panel opens instantly
        // without waiting for the full player to compose.
        // 10WH: prefetchIn caps this to current + next 2
        // (was whole queue), sequential + cached-skip inside.
        LyricsCache.prefetchIn(scope,
            playable.drop(startIdx) + playable.take(startIdx))
        // No immediate generic append after a chosen list (that tail
        // was the unrelated jump). Refill fires only when upcoming
        // runs low, artist-context first -- see maybeRefillQueue.
        if (player.refillEnabled) maybeRefillQueue()
    }

    // Bundle197: every track change (auto-advance, next/
    // prev, seek-to-queue) and every next-track change
    // (refill append, queue edit/reorder) re-warms current
    // + next lyrics. Keyed on both ids, deduped inside
    // LyricsCache, so this never double-fetches.
    LaunchedEffect(player.current?.videoId,
        player.queue.map { it.videoId }) {
        // 10WH: every advance/skip/queue change refills the
        // current + next 2 window (prefetchIn caps + cancels
        // the stale loop).
        LyricsCache.prefetchIn(scope,
            player.queue.drop(player.index.coerceAtLeast(0)))
    }

    // Catalogue duration missing on the playing track (stream would
    // show extra duration): look the same video up in search and
    // patch the queue entry with the catalogue duration.
    LaunchedEffect(player.current?.videoId, player.index) {
        val cur = player.current ?: return@LaunchedEffect
        val vid = cur.videoId ?: return@LaunchedEffect
        // Local duration was measured from the file on import;
        // there is no catalogue row to confirm against.
        if (LocalImports.isLocal(vid)) return@LaunchedEffect
        // Duration confirm on every track start: re-read the
        // catalogue row (tracks/{id}), identity-checked by video
        // id, search fallback, one retry when still missing. The
        // confirmed catalogue value patches every queue row of the
        // song; until it lands the total stays 0:00, never stream.
        var confirmed: Long? = null
        for (attempt in 0..1) {
            val fresh = runCatching { Api.track(cur.id) }.getOrNull()
            confirmed = fresh?.takeIf {
                (it.videoId == vid || it.id == cur.id) && it.durationMs != null
            }?.durationMs
            if (confirmed == null) {
                confirmed = runCatching {
                    Api.search("${cur.title} ${cur.displayArtist}")
                        .optJSONArray("results").tracks()
                        .firstOrNull { it.videoId == vid && it.durationMs != null }
                        ?.durationMs
                }.getOrNull()
            }
            if (confirmed != null) break
            if (attempt == 0) delay(3_000)
        }
        // 15s floor: a bogus ~2s confirm must never patch the queue
        // (that was the Tems 0-2s loop, repeat-one included).
        val ms = confirmed?.takeIf { it >= 15_000 } ?: return@LaunchedEffect
        if (player.current?.videoId != vid) return@LaunchedEffect
        if (cur.durationMs == ms) return@LaunchedEffect
        player.queue = player.queue.map {
            if (it.videoId == vid) it.copy(durationMs = ms) else it
        }
        Api.logProof("duration confirmed id=$vid cat=$ms was=${cur.durationMs}")
    }

    fun toggleLike(t: Track) {
        val vid = t.videoId ?: return
        if (LocalImports.isLocal(vid)) {
            toast = "Imported songs stay on this phone"
            return
        }
        val was = vid in likedIds
        likedIds = if (was) likedIds - vid else likedIds + vid
        ctx.getSharedPreferences("themis",
            android.content.Context.MODE_PRIVATE).edit()
            .putStringSet("liked_ids", likedIds)
            .putString("liked_ids_user", userId).apply()
        scope.launch {
            runCatching { Api.toggleLike(t) }
                .onSuccess { liked ->
                    likedIds = if (liked) likedIds + vid else likedIds - vid
                    if (liked && player.current?.videoId == vid) {
                        val a = t.displayArtist.lowercase()
                        player.sessionPositiveArtists[a] =
                            (player.sessionPositiveArtists[a] ?: 0) + 1
                        // Like of current: seeded refill append.
                        maybeRefillQueue(forceSeed = player.current ?: t)
                    }
                }
                .onFailure { likedIds = if (was) likedIds + vid else likedIds - vid }
        }
    }

    // Dedupe add/play-next: same song (video id or title+artist)
    // never stacks twice; an existing copy moves instead.
    fun isSameSong(a: Track, b: Track): Boolean =
        (a.videoId != null && a.videoId == b.videoId) || a.id == b.id ||
            songKeyOf(a) == songKeyOf(b)

    fun removeQueueDuplicates(t: Track) {
        val c = player.controller ?: return
        val dupIdx = player.queue.indices.filter {
            it != player.index && isSameSong(player.queue[it], t)
        }
        if (dupIdx.isEmpty()) return
        val removedBefore = dupIdx.count { it < player.index }
        dupIdx.sortedDescending().forEach { c.removeMediaItem(it) }
        player.queue = player.queue.filterIndexed { i, _ -> i !in dupIdx.toSet() }
        player.index = (player.index - removedBefore).coerceAtLeast(0)
    }

    fun playNext(t: Track) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            scope.launch(Dispatchers.Main) { playNext(t) }
            return
        }
        val c = player.controller ?: return
        if (player.queue.isEmpty()) { playQueue(listOf(t), 0); return }
        if (player.current?.let { isSameSong(it, t) } == true) {
            toast = "Already playing"; return
        }
        if (player.queue.getOrNull(player.index + 1)
                ?.let { isSameSong(it, t) } == true) {
            toast = "Already up next"; return
        }
        removeQueueDuplicates(t)
        val at = (player.index + 1).coerceAtMost(player.queue.size)
        player.queue = player.queue.toMutableList().apply { add(at, t) }
        c.addMediaItem(at, mediaItemOf(t))
        toast = "Playing next: ${t.title}"
    }

    fun addToQueue(t: Track) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            scope.launch(Dispatchers.Main) { addToQueue(t) }
            return
        }
        val c = player.controller ?: return
        if (player.queue.isEmpty()) { playQueue(listOf(t), 0); return }
        if (player.current?.let { isSameSong(it, t) } == true) {
            toast = "Already playing"; return
        }
        removeQueueDuplicates(t)
        player.queue = player.queue + t
        c.addMediaItem(mediaItemOf(t))
        toast = "Added to queue"
    }

    BackHandler(enabled = showYouTube || showPlayer ||
        showProfileDrawer || dest != null) {
        // Overlays first: back from Connect YouTube used to exit
        // the app entirely (no handler claimed it).
        when {
            showYouTube -> showYouTube = false
            showProfileDrawer -> showProfileDrawer = false
            showPlayer -> showPlayer = false
            else -> popDest()
        }
    }

    val actions = Actions(
        playQueue = { tracks, i -> playQueue(tracks, i) },
        playQueueNoFlow = { tracks, i -> playQueue(tracks, i, appendFlow = false) },
        playQueueContext = { tracks, i, artist ->
            playQueue(tracks, i, contextArtist = artist)
        },
        openArtist = {
            pushDest(Dest.Artist(primaryArtistName(it).ifBlank { it.trim() }))
        },
        openDest = { pushDest(it) },
        openYou = { tab = "you"; destStack = emptyList() },
        openProfileDrawer = { showProfileDrawer = true },
        switchTab = { id ->
            tab = id; destStack = emptyList()
            showProfileDrawer = false; showYouTube = false
            showPlayer = false
        },
        currentTab = tab,
        tabBadge = if (socialRevealed) unread + notifExtra else 0,
        openPlayer = { showPlayer = true },
        toggleLike = { toggleLike(it) },
        likedIds = likedIds,
        playNext = { playNext(it) },
        addToQueue = { addToQueue(it) },
        toast = { toast = it },
        userId = userId,
        currentVideoId = player.current?.videoId,
        connectYouTube = { showYouTube = true },
        ownArtists = ownArtists,
        currentTrack = player.current,
        playerPlaying = player.playing,
        playerProgressProvider = {
            if (player.duration > 0)
                (player.position.toFloat() / player.duration)
                    .coerceIn(0f, 1f) else 0f
        },
        togglePlayer = {
            if (player.playing) player.controller?.pause()
            else {
                ExplicitClaimState.register(
                    player.current?.videoId,
                    runCatching {
                        ctx.getSystemService(AudioManager::class.java)
                            ?.isMusicActive == true
                    }.getOrDefault(false),
                    System.currentTimeMillis())
                player.controller?.play()
            }
        },
        setPlayerPlaying = { wantPlaying ->
            if (wantPlaying) {
                if (!player.playing) {
                    ExplicitClaimState.register(
                        player.current?.videoId,
                        runCatching {
                            ctx.getSystemService(
                                AudioManager::class.java)
                                ?.isMusicActive == true
                        }.getOrDefault(false),
                        System.currentTimeMillis())
                }
                player.controller?.play()
            } else {
                player.controller?.pause()
            }
        },
        nextPlayer = { player.controller?.seekToNextMediaItem() },
        prevPlayer = {
            val c = player.controller
            if (c != null && c.currentPosition > 3000) c.seekTo(0)
            else c?.seekToPreviousMediaItem()
        },
        queue = player.queue,
        queueIndex = player.index,
        playerPositionProvider = { player.position },
        seekToPositionMs = { ms ->
            android.os.Handler(android.os.Looper.getMainLooper()).post {
                player.controller?.seekTo(ms.coerceAtLeast(0L))
            }
        },
        restoreUpcomingAfterDj = { upcoming ->
            // MediaController is main-thread only; DJ entry calls
            // this after a network fetch resumes off-main
            // (CI 51177615447 crash). Always post to main.
            android.os.Handler(android.os.Looper.getMainLooper()).post {
            val c = player.controller
            if (c != null) {
                // Timeline edit behind the playing item only:
                // current song keeps playing, Next becomes the
                // restored normal queue.
                while (c.mediaItemCount > player.index + 1) {
                    c.removeMediaItem(c.mediaItemCount - 1)
                }
                upcoming.forEach { c.addMediaItem(mediaItemOf(it)) }
                player.queue = player.queue.take(player.index + 1) + upcoming
                // Refill still fetching for the DJ queue is stale.
                player.queueGeneration++
                Api.logProof("dj restore upcoming n=${upcoming.size}")
            }
            }
        },
        playQueueFromDj = { tracks, i ->
            playQueue(tracks, i, fromDj = true)
        },
        openInbox = {
            if (socialRevealed) { tab = "inbox"; destStack = emptyList() }
        },
        seekToQueueIndex = { idx ->
            android.os.Handler(android.os.Looper.getMainLooper()).post {
            val c = player.controller
            if (c != null && idx in player.queue.indices) {
                player.index = idx
                c.seekTo(idx, 0L)
                c.prepare()
                c.play()
                Api.logProof("dj switch seek idx=$idx")
            }
            }
        },
    )

    // DJ mini-set boundary commentary (root-level so it lands
    // even if the DJ screen was closed after a mid-song entry;
    // disarmed when the pre-DJ queue is restored).
    if (ThemisFlags.DJ_ENABLED) DjSetWatcher(
        currentVideoId = player.current?.videoId,
        playing = player.playing,
        pause = { player.controller?.pause() },
        play = { player.controller?.play() },
    )

    // Miniplayer DJ wave tap (0.5.14): DJ Switch in place.
    val rootDjSwitch = rememberDjSwitch(
        hasTrack = player.current != null,
        playing = player.playing,
        nextArtist = player.queue
            .getOrNull(player.index + 1)?.displayArtist,
        toggle = { if (player.playing) player.controller?.pause()
            else player.controller?.play() },
        next = { player.controller?.seekToNextMediaItem() },
        queue = player.queue,
        queueIndex = player.index,
        seekToIndex = actions.seekToQueueIndex,
    )

    // ---- Parity12 audio: sleep timer, normalise, quick actions ----
    LaunchedEffect(Unit) { ParityAudio.init(ctx); Parity198.init(ctx) }
    // Sleep timer tick: fade the last 10s, pause at zero, restore
    // volume so the next play is not silent.
    LaunchedEffect(ParityAudio.sleepUntilMs) {
        val until = ParityAudio.sleepUntilMs
        if (until <= 0L) return@LaunchedEffect
        while (true) {
            val left = until - System.currentTimeMillis()
            if (left <= 0L) break
            if (left < 10_000L) {
                player.controller?.volume =
                    (left / 10_000f).coerceIn(0.05f, 1f)
            }
            delay(500)
        }
        player.controller?.pause()
        player.controller?.volume = 1f
        ParityAudio.clearSleep()
        toast = "Sleep timer: paused"
    }
    // Sleep at end of track: index move while armed pauses instead
    // of rolling into the next song.
    var sleepArmedIndex by remember { mutableIntStateOf(-1) }
    LaunchedEffect(ParityAudio.sleepAtTrackEnd, player.index) {
        if (!ParityAudio.sleepAtTrackEnd) {
            sleepArmedIndex = -1; return@LaunchedEffect
        }
        if (sleepArmedIndex < 0) {
            sleepArmedIndex = player.index
        } else if (player.index != sleepArmedIndex) {
            player.controller?.pause()
            ParityAudio.clearSleep()
            toast = "Sleep timer: paused"
        }
    }
    // Normalise: server loudness factor per track, iPhone parity
    // (clamp 0.25..3, server caps boost at +9 dB / factor 2.82).
    // Attenuation via controller volume (caps at 1); boost via
    // LoudnessEnhancer on the session -- quiet masters actually
    // come UP now, not just loud ones down.
    LaunchedEffect(player.current?.videoId, Parity198.eqPreset) {
        Parity198.applyEq()
    }
    LaunchedEffect(player.current?.videoId, ParityAudio.normaliseOn) {
        val c = player.controller ?: return@LaunchedEffect
        // Reset first, every track: the previous song's gain must
        // never bleed into this one while loudness loads.
        c.volume = 1f
        ParityAudio.applyLoudnessBoost(1f)
        if (!ParityAudio.normaliseOn) return@LaunchedEffect
        val vid = player.current?.videoId ?: return@LaunchedEffect
        val factor = Api.loudnessFactor(vid)
        // Api resumes off the main thread; MediaController volume
        // must be set on its application thread (proof crash).
        withContext(Dispatchers.Main) {
            if (player.current?.videoId == vid) {
                val f = (factor?.toFloat() ?: 1f).coerceIn(0.25f, 3f)
                c.volume = f.coerceIn(0.25f, 1f)
                ParityAudio.applyLoudnessBoost(f)
            }
        }
    }
    // Quick actions menu names the current song + like state.
    LaunchedEffect(player.current?.videoId, likedIds) {
        QuickActions.update(ctx, player.current,
            player.current?.videoId in likedIds)
    }
    var handledShortcut by remember { mutableIntStateOf(0) }
    LaunchedEffect(shortcutSignal) {
        if (shortcutSignal == 0 || shortcutSignal == handledShortcut)
            return@LaunchedEffect
        handledShortcut = shortcutSignal
        when (shortcutKind) {
            "play" -> player.controller?.play()
            "like" -> player.current?.let { toggleLike(it) }
            "search" -> { tab = "search"; destStack = emptyList() }
            "liked" -> {
                tab = "library"; destStack = emptyList()
                pushDest(Dest.Smart("liked", "Liked Songs"))
            }
        }
    }

    // Share deep link: open the shared song/artist/playlist/album.
    var handledDeepLink by remember { mutableIntStateOf(0) }
    LaunchedEffect(deepLinkSignal) {
        val link = deepLink ?: return@LaunchedEffect
        if (deepLinkSignal == 0 || deepLinkSignal == handledDeepLink) return@LaunchedEffect
        handledDeepLink = deepLinkSignal
        when (link.kind) {
            "artist" -> if (link.name.isNotBlank())
                pushDest(Dest.Artist(primaryArtistName(link.name).ifBlank { link.name }))
            "playlist" -> if (link.id.isNotBlank())
                pushDest(Dest.Playlist(link.id, link.name.ifBlank { "Playlist" }))
            "taste" -> pushDest(Dest.Blend(link.id))
            "circle" -> if (link.id.isNotBlank())
                pushDest(Dest.Circle(link.id.uppercase()))
            "blend" -> if (link.id.isNotBlank())
                pushDest(Dest.BlendInvite(link.id))
            "collab" -> pushDest(Dest.Collab(link.id))
            "album" -> if (link.artist.isNotBlank())
                pushDest(Dest.Artist(primaryArtistName(link.artist).ifBlank { link.artist }))
                else toast = link.name
            else -> { // track
                if (link.videoId.isNotBlank()) {
                    playQueue(listOf(Track(
                        id = link.videoId, videoId = link.videoId,
                        title = link.title.ifBlank { "Shared song" },
                        artist = cleanArtistName(link.artist).ifBlank { "THEMIS" })), 0)
                    showPlayer = true
                } else if (link.title.isNotBlank()) {
                    // No video id in the link: resolve through catalogue
                    // search (title+artist, then title alone), prefer
                    // an exact title match, play it (same as iOS).
                    var hit: Track? = null
                    // Retry: a server flap must not drop a shared song.
                    for (attempt in 0..2) {
                      if (attempt > 0) kotlinx.coroutines.delay(3000)
                      for (q in listOf("${link.title} ${link.artist}", link.title)) {
                        val results = runCatching {
                            Api.search(q).optJSONArray("results").tracks()
                        }.getOrDefault(emptyList())
                        hit = results.firstOrNull {
                            it.title.equals(link.title, ignoreCase = true)
                        } ?: results.firstOrNull()
                        if (hit != null) break
                      }
                      if (hit != null) break
                    }
                    Api.logProof("deeplink track title=${link.title} " +
                        "hit=${hit?.title}/${hit?.videoId}")
                    if (hit != null) {
                        destStack = emptyList()
                        playQueue(listOf(hit), 0); showPlayer = true
                    } else toast = "Could not find ${link.title} on THEMIS"
                }
            }
        }
    }

    // Docked tab bar + floating miniplayer overlay (bundle185):
    // content scrolls under both, Discover art runs full-bleed
    // behind them. Dock follows Appearance (Glass translucent,
    // Classic solid) the same on API 26 and 35. The pad is
    // measured from the
    // physical bottom edge and includes the navigation-bar
    // inset, which lives inside the tab bar.
    Box(Modifier.fillMaxSize().background(Bg)) {
        val d = dest
        val onDiscover = d == null && tab == "discover"
        val navBottom = with(LocalDensity.current) {
            WindowInsets.navigationBars.getBottom(this).toDp()
        }
        val tabBar = TabBarHeight + navBottom
        val bottomPad = when {
            inboxThreadOpen -> 0.dp
            // Discover: text sits just above the miniplayer with a
            // small gap (Excel: down a bit more) — overlay top is
            // tabBar + 8 gap + 63 miniplayer, so overlay - 3
            // leaves the column's 8dp bottom pad minus 3dp of
            // empty overlap, ~5dp visible gap (as before).
            onDiscover && player.current != null ->
                tabBar + MiniTabGap + MiniPlayerHeight - 3.dp
            onDiscover -> tabBar
            // Recap/Wrapped hides the mini-player (Excel Dec25):
            // tab-bar-only pad, no dead space where the pill was.
            // Clearances match the floating-dock pads: 29dp above
            // the miniplayer, 32dp above the tab bar alone.
            d is Dest.Recap -> tabBar + 32.dp
            player.current != null ->
                tabBar + MiniTabGap + MiniPlayerHeight + 29.dp
            else -> tabBar + 32.dp
        } + if (showDownloadPill) 60.dp else 0.dp
        Box(Modifier.fillMaxSize()
            .windowInsetsPadding(WindowInsets.statusBars)
            .padding(bottom = bottomPad)) {
            // Bundle192 Material transitions (Excel pick):
            // tab switch = M3 fade-through (outgoing fade,
            // incoming fade + scale from 0.92); Dest push/pop
            // = M3 shared-axis X (slide + fade, direction by
            // stack depth). Sheets/menus/dialogs keep their
            // Material defaults.
            AnimatedContent(
                targetState = ScreenKey(d, tab, destStack.size),
                transitionSpec = {
                    val hierarchical =
                        initialState.dest != null ||
                            targetState.dest != null
                    if (hierarchical) {
                        val forward =
                            targetState.depth >= initialState.depth
                        val dir = if (forward) 1 else -1
                        (slideInHorizontally(
                            tween(300, easing = FastOutSlowInEasing)
                        ) { full -> dir * full / 4 } +
                            fadeIn(tween(300,
                                easing = FastOutSlowInEasing)))
                            .togetherWith(
                                slideOutHorizontally(
                                    tween(300,
                                        easing = FastOutSlowInEasing)
                                ) { full -> -dir * full / 4 } +
                                    fadeOut(tween(300,
                                        easing = FastOutSlowInEasing)))
                    } else {
                        (fadeIn(tween(210, delayMillis = 90,
                            easing = FastOutSlowInEasing)) +
                            scaleIn(tween(210, delayMillis = 90,
                                easing = FastOutSlowInEasing),
                                initialScale = 0.92f))
                            .togetherWith(
                                fadeOut(tween(90,
                                    easing = FastOutSlowInEasing)))
                    }
                },
                label = "screenTransition",
            ) { key ->
            val d = key.dest
            val tab = key.tab
            when {
                d is Dest.Artist -> ArtistScreen(d.name, actions) { popDest() }
                d is Dest.Playlist -> PlaylistScreen(d.id, d.name, actions) { popDest() }
                d is Dest.TrackList -> TrackListScreen(d.title, d.tracks, actions,
                    searchable = d.searchable) { popDest() }
                d is Dest.Genre -> GenreScreen(d.genre, actions) { popDest() }
                d is Dest.Smart -> SmartScreen(d.key, d.name, actions) { popDest() }
                d is Dest.People -> PeopleListScreen(d, actions) { popDest() }
                d is Dest.UserProfile -> UserProfileScreen(d.handle, actions) { popDest() }
                d is Dest.Recap -> RecapScreen(actions) { popDest() }
                d is Dest.Import -> ImportScreen(actions) { popDest() }
                d is Dest.Downloads -> DownloadsScreen(actions) { popDest() }
                d is Dest.Notifications -> NotificationsScreen(actions) { popDest() }
                d is Dest.Settings -> YouScreen(me, actions, social,
                    socialRevealed, player, onSignOut,
                    settingsOnly = true, onBack = { popDest() })
                d is Dest.Recents -> RecentsScreen(actions) { popDest() }
                d is Dest.Privacy -> PrivacyScreen(actions) { popDest() }
                d is Dest.Blend -> BlendScreen(d.code, actions) { popDest() }
                d is Dest.Collab -> CollabScreen(d.code, actions) { popDest() }
                d is Dest.Recs -> RecsScreen(actions) { popDest() }
                d is Dest.Accounts -> AccountsScreen(me, actions,
                    onSwitchAccount, onAddAccount) { popDest() }
                d is Dest.QuickActions -> QuickActionsScreen(actions) { popDest() }
                d is Dest.DJ && ThemisFlags.DJ_ENABLED ->
                    DjScreen(actions) { popDest() }
                d is Dest.Circle -> CircleScreen(actions, d.code,
                    onBack = { popDest() })
                d is Dest.BlendPlaylist -> BlendPlaylistScreen(
                    actions, d.id) { popDest() }
                d is Dest.BlendInvite -> BlendInviteScreen(
                    actions, d.code,
                    onOpenBlend = {
                        pushDest(Dest.BlendPlaylist(it))
                    }) { popDest() }
                tab == "home" -> HomeScreen(me, actions)
                tab == "discover" -> DiscoverScreen(actions, player, social, socialRevealed, me,
                    covered = showPlayer)
                tab == "search" -> SearchScreen(actions)
                tab == "library" -> LibraryScreen(actions)
                tab == "inbox" && socialRevealed -> key(chatProofDemo) {
                    InboxScreen(
                        social, actions, inboxUnreadBySender, chatProofDemo,
                    ) { inboxThreadOpen = it }
                }
                else -> YouScreen(me, actions, social, socialRevealed, player, onSignOut)
            }
            }
        }
        if (showYouTube) {
            // Bundle189: dock stationed over YouTube connect
            // too (was the one Dest hiding the whole dock
            // column). The screen sits in the bottomPad box so
            // the WebView ends above the dock instead of its
            // sign-in controls sliding under the miniplayer.
            Box(Modifier.fillMaxSize().padding(bottom = bottomPad)) {
                YouTubeConnectScreen { showYouTube = false }
            }
        }
        // Bundle189: profile drawer composes BELOW the dock
        // column, so miniplayer + tab bar stay stationed over
        // its dim; a tab tap closes the drawer (switchTab).
        if (showProfileDrawer) {
            ProfileDrawer(me, social,
                updatesBadge = unread + notifExtra,
                onDismiss = { showProfileDrawer = false },
                onViewProfile = {
                    showProfileDrawer = false
                    tab = "you"; destStack = emptyList()
                },
                onRecents = {
                    showProfileDrawer = false; pushDest(Dest.Recents)
                },
                onUpdates = {
                    showProfileDrawer = false
                    pushDest(Dest.Notifications)
                },
                onSettings = {
                    showProfileDrawer = false; pushDest(Dest.Settings)
                },
                current = player.current,
                onOpenSong = {
                    showProfileDrawer = false; showPlayer = true
                })
        }
        Column(
            Modifier.align(Alignment.BottomCenter).fillMaxWidth()
                // Chat thread hides tab bar + miniplayer; toast /
                // download pill still sit above the nav bar, as
                // they did when the root consumed the inset.
                .then(if (inboxThreadOpen)
                    Modifier.navigationBarsPadding() else Modifier)) {
            if (toast.isNotBlank()) {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 16.dp)
                        .clip(RoundedCornerShape(99.dp))
                        .themisSurface(RoundedCornerShape(99.dp),
                            CardRaised, alpha = 0.86f, lighten = 0.10f)
                        .padding(horizontal = 18.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(toast, color = Color.White, modifier = Modifier.weight(1f),
                        maxLines = 1, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                    IconButton(onClick = { toast = "" }, Modifier.size(28.dp)) {
                        Icon(KubaiIcons.X, "Dismiss", tint = Dim,
                            modifier = Modifier.size(16.dp))
                    }
                }
                Spacer(Modifier.height(8.dp))
                LaunchedEffect(toast) { delay(3500); toast = "" }
            }
            // Notifications denied = visible route back, not a dead
            // end (0.5.8): banner once the ask has happened and the
            // permission is still off; rationale re-asks, permanent
            // denial deep-links to system settings. Re-checked on
            // every resume via resumeSignal.
            val notifOff = remember(resumeSignal) {
                Build.VERSION.SDK_INT >= 33 &&
                    ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
                        .getBoolean("notif_asked_v2", false) &&
                    ContextCompat.checkSelfPermission(ctx,
                        Manifest.permission.POST_NOTIFICATIONS) !=
                        PackageManager.PERMISSION_GRANTED
            }
            if (notifOff && !inboxThreadOpen) {
                Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .themisSurface(RoundedCornerShape(16.dp),
                        CardRaised, alpha = 0.86f, lighten = 0.10f)
                    .clickable {
                        val act = ctx as? Activity
                        if (act != null && ActivityCompat
                                .shouldShowRequestPermissionRationale(act,
                                    Manifest.permission.POST_NOTIFICATIONS)) {
                            notifLauncher.launch(
                                Manifest.permission.POST_NOTIFICATIONS)
                        } else {
                            runCatching { ctx.startActivity(Intent(
                                android.provider.Settings
                                    .ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(android.provider.Settings
                                    .EXTRA_APP_PACKAGE, ctx.packageName)) }
                        }
                    }
                    .padding(horizontal = 16.dp, vertical = 12.dp)
                    .testTag("notif_permission_banner_main"),
                    verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Notifications off", color = Color.White,
                            fontSize = 14.sp, fontWeight = FontWeight.Bold)
                        Text("Messages won't banner until you turn them on",
                            color = Dim, fontSize = 13.sp)
                    }
                    Text("Turn on", color = Color.White, fontSize = 13.sp,
                        fontWeight = FontWeight.Bold)
                }
                Spacer(Modifier.height(8.dp))
            }
            // Offline pill (iOS MainTabs exact): download icon 16,
            // "You're offline \u2014 your downloads are ready" 13.5
            // bold, spacing 8, padding h16 v10, glass capsule,
            // shadow 10; tap opens Downloads. Hidden in chat
            // thread (iOS !chatPushed) and on Downloads itself.
            // State from Connectivity.kt (seeded synchronously, so
            // offline cold launch shows at once).
            if (isOffline && !inboxThreadOpen &&
                dest !is Dest.Downloads) {
                Row(
                    Modifier.padding(horizontal = 16.dp)
                        .align(Alignment.CenterHorizontally)
                        .shadow(10.dp, RoundedCornerShape(99.dp))
                        .clip(RoundedCornerShape(99.dp))
                        .themisSurface(RoundedCornerShape(99.dp),
                            CardRaised, alpha = 0.86f, lighten = 0.10f)
                        .clickable { pushDest(Dest.Downloads) }
                        .padding(horizontal = 16.dp, vertical = 10.dp)
                        .testTag("offline_banner"),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Icon(KubaiIcons.Download, null, tint = Color.White,
                        modifier = Modifier.size(16.dp))
                    Text("You're offline \u2014 your downloads are ready",
                        color = Color.White, fontSize = 13.5.sp,
                        fontWeight = FontWeight.Bold, maxLines = 1)
                }
                Spacer(Modifier.height(8.dp))
            }
            // Download queue pill (Inkmic queue control): live
            // aggregate progress + pause/resume, tap opens Downloads.
            if (showDownloadPill) {
                DownloadQueuePill(
                    records = downloadRecords,
                    active = downloadsActive,
                    onOpen = { pushDest(Dest.Downloads) },
                    onDismissFailed = {
                        dismissedFailedSignature = failedSignature
                    },
                )
                Spacer(Modifier.height(8.dp))
            }
            // Mini-player everywhere except inbox/chat thread and
            // Recap/Wrapped (Excel Dec25), Discover included.
            if (!inboxThreadOpen && dest !is Dest.Recap) player.current?.let { t ->
                MiniPlayer(t, player.playing,
                    // Provider, not a value: root must not read
                    // position (500ms tick recomposed the root).
                    progressProvider = {
                        if (player.duration > 0)
                            (player.position.toFloat() / player.duration)
                                .coerceIn(0f, 1f) else 0f
                    },
                    onOpen = { showPlayer = true },
                    onToggle = {
                        if (player.playing) player.controller?.pause()
                        else player.controller?.play()
                    },
                    onPrev = {
                        val c = player.controller
                        if (c != null && c.currentPosition > 3000) c.seekTo(0)
                        else c?.seekToPreviousMediaItem()
                    },
                    onNext = { player.controller?.seekToNextMediaItem() },
                    onDjSwitch = rootDjSwitch,
                    liked = t.videoId in likedIds,
                    onLike = { toggleLike(t) })
                Spacer(Modifier.height(MiniTabGap))
            }
            // Docked tab bar, no selected bubble (bundle185,
            // Excel Dec 26): full width on the bottom edge, no
            // floating side/bottom gaps, solid #121212 Dock with the
            // navigation-bar inset padded inside the bar and a
            // hairline on top. Selected = filled Kubai icon +
            // white bold label, unselected = outline + grey.
            // Tabs stay 5. Hidden inside a chat thread; back
            // returns to the inbox.
            if (!inboxThreadOpen) TabBarRow(
                selectedTab = if (dest == null) tab else null,
                badge = if (socialRevealed) unread + notifExtra else 0,
                onTab = actions.switchTab)
        }
    }

    // Bundle192 Material transition: full player rises
    // from the miniplayer edge (shared-axis Y slide + fade)
    // and drops back on close; size/content unchanged.
    AnimatedVisibility(
        visible = showPlayer,
        enter = slideInVertically(
            tween(300, easing = FastOutSlowInEasing)) { it } +
            fadeIn(tween(300, easing = FastOutSlowInEasing)),
        exit = slideOutVertically(
            tween(300, easing = FastOutSlowInEasing)) { it } +
            fadeOut(tween(300, easing = FastOutSlowInEasing)),
        label = "playerTransition",
    ) {
        NowPlayingScreen(player, actions, onClose = { showPlayer = false })
    }
}

/** Bundle187 profile drawer: avatar tap opens a left drawer over
 *  a dimmed page (~82% width, max 340dp), flat solid
 *  (bundle192: glass only on ... menus; bundle193:
 *  opaque darker #141414 + 0.72 scrim, readable parity).
 *  Rows are all real
 *  destinations; no Add account
 *  until multi-account is real in the drawer. */
@Composable
fun ProfileDrawer(me: JSONObject, social: SocialMe?,
                  updatesBadge: Int, onDismiss: () -> Unit,
                  onViewProfile: () -> Unit, onRecents: () -> Unit,
                  onUpdates: () -> Unit, onSettings: () -> Unit,
                  current: Track? = null,
                  onOpenSong: () -> Unit = {}) {
    val ctx = LocalContext.current
    // Android207: display-name-first identity, never the
    // sign-in email. display_name -> @handle -> Listener.
    val name = me.optStr("display_name")
        .ifBlank { me.optStr("handle") }
        .ifBlank { social?.handle.orEmpty() }
        .ifBlank { "Listener" }
    val pic = ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
        .getString("avatar_url_" + me.optStr("username"), null)
        ?: Api.mediaUrl(me.optStr("picture").ifBlank { null })
    Box(Modifier.fillMaxSize().testTag("profile_drawer")) {
        Box(Modifier.fillMaxSize()
            .background(Color.Black.copy(alpha = 0.72f))
            .clickable { onDismiss() }
            .testTag("profile_drawer_scrim"))
        Column(Modifier.fillMaxHeight()
            .widthIn(max = 340.dp).fillMaxWidth(0.82f)
            // Bundle192: drawer solid -- glass is ... menus
            // only. Bundle193: opaque darker than
            // CardRaised (#242424) for readability parity.
            .clip(RoundedCornerShape(topEnd = 24.dp,
                bottomEnd = 24.dp))
            .background(Color(0xFF141414))
            .windowInsetsPadding(WindowInsets.statusBars)
            .navigationBarsPadding()
            .padding(horizontal = 20.dp, vertical = 18.dp)) {
            Row(Modifier.fillMaxWidth().clickable { onViewProfile() }
                .testTag("drawer_view_profile"),
                verticalAlignment = Alignment.CenterVertically) {
                if (pic != null) {
                    Cover(pic, Modifier.size(56.dp), radius = 99,
                        desc = name, border = false)
                } else {
                    // Bundle203: B/W fallback, no coloured disc.
                    Box(Modifier.size(56.dp).clip(CircleShape)
                        .background(Color.White)
                        .border(1.dp, Color.Black, CircleShape),
                        Alignment.Center) {
                        Text(name.take(1).uppercase().ifBlank { "T" },
                            color = Color.Black, fontSize = 22.sp,
                            fontWeight = FontWeight.Bold)
                    }
                }
                Spacer(Modifier.width(14.dp))
                Column(Modifier.weight(1f)) {
                    Text(name, color = Color.White, fontSize = 19.sp,
                        fontWeight = FontWeight.Bold, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                    Text("View profile", color = Dim, fontSize = 14.sp)
                }
            }
            Spacer(Modifier.height(18.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Image(painterResource(R.drawable.themis_wave_logo),
                    contentDescription = null,
                    modifier = Modifier.size(width = 44.dp,
                        height = 28.dp))
                Spacer(Modifier.width(10.dp))
                Text("THEMIS", color = Color.White, fontSize = 13.sp,
                    fontWeight = FontWeight.Bold,
                    letterSpacing = 2.2.sp)
            }
            // Bundle203: current song in the drawer (tap opens
            // the player); B/W fallback when art is missing.
            current?.let { cur ->
                Spacer(Modifier.height(18.dp))
                Row(Modifier.fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(Card)
                    .clickable { onOpenSong() }
                    .padding(12.dp)
                    .testTag("drawer_song"),
                    verticalAlignment = Alignment.CenterVertically) {
                    val art = LocalImports.coverUri(cur.videoId)
                        ?: Downloads.coverUri(cur.videoId)
                        ?: cur.art(240)
                    if (art != null) {
                        Cover(art, Modifier.size(48.dp), radius = 8,
                            desc = cur.title, trimBars = true,
                            fallbacks = cur.artFallbacks())
                    } else {
                        Box(Modifier.size(48.dp)
                            .clip(RoundedCornerShape(8.dp))
                            .background(Color.White),
                            Alignment.Center) {
                            Icon(KubaiIcons.Music, null,
                                tint = Color.Black,
                                modifier = Modifier.size(22.dp))
                        }
                    }
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text("Now playing", color = Dim,
                            fontSize = 12.sp)
                        Text(cur.title, color = Color.White,
                            fontSize = 16.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis)
                        Text(cur.displayArtist, color = Dim,
                            fontSize = 13.sp, maxLines = 1,
                            overflow = TextOverflow.Ellipsis)
                    }
                }
            }
            Spacer(Modifier.height(20.dp))
            @Composable
            fun DrawerRow(icon: ImageVector, label: String,
                          badge: Int, tag: String,
                          onClick: () -> Unit) {
                Row(Modifier.fillMaxWidth().heightIn(min = 56.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .background(Card)
                    .clickable { onClick() }
                    .padding(horizontal = 14.dp)
                    .testTag(tag),
                    verticalAlignment = Alignment.CenterVertically) {
                    Icon(icon, null, tint = Color.White,
                        modifier = Modifier.size(24.dp))
                    Spacer(Modifier.width(16.dp))
                    Text(label, color = Color.White, fontSize = 17.sp,
                        fontWeight = FontWeight.Medium,
                        modifier = Modifier.weight(1f))
                    if (badge > 0) {
                        Box(Modifier.defaultMinSize(
                                minWidth = 22.dp, minHeight = 22.dp)
                            .clip(RoundedCornerShape(99.dp))
                            .background(Color.White)
                            .padding(horizontal = 6.dp),
                            Alignment.Center) {
                            Text(if (badge > 99) "99+" else "$badge",
                                color = Color.Black, fontSize = 12.sp,
                                fontWeight = FontWeight.Bold)
                        }
                    }
                }
            }
            DrawerRow(KubaiIcons.List, "Recents", 0,
                "drawer_recents", onRecents)
            Spacer(Modifier.height(10.dp))
            DrawerRow(KubaiIcons.Bell, "Updates", updatesBadge,
                "drawer_updates", onUpdates)
            Spacer(Modifier.height(10.dp))
            DrawerRow(KubaiIcons.Settings, "Settings",
                0, "drawer_settings", onSettings)
        }
    }
}

/** Bundle187 Recents: full listening history (GET history, all
 *  days the server returns), tap plays that day's queue. */
@Composable
fun RecentsScreen(actions: Actions, onBack: () -> Unit) {
    var days by remember {
        mutableStateOf<List<Pair<String, List<Track>>>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    fun load() {
        loading = true; error = ""
        scope.launch {
            runCatching {
                val arr = Api.get("history").optJSONArray("days")
                val out = mutableListOf<Pair<String, List<Track>>>()
                if (arr != null) for (i in 0 until arr.length()) {
                    val d = arr.optJSONObject(i) ?: continue
                    val ts = mutableListOf<Track>()
                    d.optJSONArray("tracks")?.let { rows ->
                        for (j in 0 until rows.length()) {
                            val row = rows.optJSONObject(j) ?: continue
                            val t = Track.from(
                                row.optJSONObject("track") ?: row)
                            if (t.playable) ts += t
                        }
                    }
                    if (ts.isNotEmpty())
                        out += d.optStr("date") to ts
                }
                out
            }.onSuccess { days = it }
                .onFailure {
                    error = (it as? ApiException)?.message
                        ?: "Could not load your recents."
                }
            loading = false
        }
    }
    LaunchedEffect(Unit) { load() }
    LazyColumn(Modifier.fillMaxSize().testTag("recents_screen")) {
        item { ScreenTitle("Recents", onBack = onBack) }
        item { LoadingOrError(loading, error) { load() } }
        if (!loading && error.isBlank() && days.isEmpty()) {
            item {
                Text("Nothing played yet.", color = Dim,
                    fontSize = 14.sp,
                    modifier = Modifier.padding(
                        horizontal = 16.dp, vertical = 16.dp))
            }
        }
        for ((date, tracks) in days) {
            item(key = "recents-$date") {
                Text(date, color = Dim, fontSize = 13.sp,
                    modifier = Modifier.padding(
                        horizontal = 16.dp, vertical = 6.dp))
            }
            itemsIndexed(tracks, key = { i, t ->
                "recents-$date-$i-${t.videoId ?: t.id}"
            }) { i, t ->
                TrackRow(t, actions,
                    onClick = { actions.playQueue(tracks, i) })
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

class Actions(
    val playQueue: (List<Track>, Int) -> Unit,
    val playQueueNoFlow: (List<Track>, Int) -> Unit,
    val playQueueContext: (List<Track>, Int, String) -> Unit,
    val openArtist: (String) -> Unit,
    val openDest: (Dest) -> Unit,
    val toggleLike: (Track) -> Unit,
    val likedIds: Set<String>,
    val playNext: (Track) -> Unit,
    val addToQueue: (Track) -> Unit,
    val toast: (String) -> Unit,
    val userId: String,
    val currentVideoId: String?,
    val connectYouTube: () -> Unit = {},
    val ownArtists: Set<String> = emptySet(),
    val currentTrack: Track? = null,
    val playerPlaying: Boolean = false,
    // 0.5.56: progress/position are providers, read only by
    // the composables that draw them (miniplayer, DJ bar,
    // Circle sync) -- the root no longer reads position
    // every 500ms poll and recomposes the whole tree.
    val playerProgressProvider: () -> Float = { 0f },
    val togglePlayer: () -> Unit = {},
    // Lane A Dec30 Circle guest sync: explicit transport
    // set (iOS resume()/pause()), never blind toggle --
    // during resolve/buffering playerPlaying reads false
    // and toggle inverted the host's intended state.
    val setPlayerPlaying: (Boolean) -> Unit = {},
    val nextPlayer: () -> Unit = {},
    val prevPlayer: () -> Unit = {},
    val queue: List<Track> = emptyList(),
    val queueIndex: Int = -1,
    // DJ stop: put the pre-DJ upcoming back behind the playing
    // song without cutting it (Excel 2026-12-21 queue restore).
    val restoreUpcomingAfterDj: (List<Track>) -> Unit = {},
    // DJ Switch to next mini-set: jump the timeline to a queue
    // index and play (no-op default for preview/test Actions).
    val seekToQueueIndex: (Int) -> Unit = {},
    // DJ cold entry only: playQueue without ending the DJ
    // session it is starting (2026-12-23 explicit-play rule).
    val playQueueFromDj: (List<Track>, Int) -> Unit = { _, _ -> },
    // Circle sync (bundle179): host position push + guest
    // drift-seek. Defaults keep preview/test Actions inert.
    val playerPositionProvider: () -> Long = { 0L },
    val seekToPositionMs: (Long) -> Unit = {},
    // Inbox entry from You (tabs stay at five).
    val openInbox: () -> Unit = {},
    // Bundle185: Home avatar -> You (Settings lives there).
    val openYou: () -> Unit = {},
    // Bundle187: avatar -> profile drawer (Recents / Updates /
    // Settings and privacy). Default keeps preview/test inert.
    val openProfileDrawer: () -> Unit = {},
    // Bundle189 dock stationed everywhere: sheet footers and
    // the root dock share one tab switch (closes drawer /
    // YouTube connect / full player, clears the dest stack),
    // the current tab + You badge for the sheet clone, and a
    // miniplayer-tap route to the full player. Defaults keep
    // preview/test Actions inert.
    val switchTab: (String) -> Unit = {},
    val currentTab: String = "home",
    val tabBadge: Int = 0,
    val openPlayer: () -> Unit = {},
) {
    val playerProgress: Float get() = playerProgressProvider()
    val playerPositionMs: Long get() = playerPositionProvider()
}

/** THEMIS own-device label (Settings + Google sign-in session).
 *  This is deliberately separate from the OnDeviceResolver client
 *  identity (ANDROID_VR / VISIONOS deviceModel), which Excel said
 *  to leave exactly as is. The label is the real phone: e.g. an
 *  Infinix reports its own manufacturer/model, never a hardcoded
 *  Pixel. */
fun themisDeviceLabel(): String {
    val maker = Build.MANUFACTURER.orEmpty().trim()
    val model = Build.MODEL.orEmpty().trim()
    return when {
        model.isBlank() -> maker.ifBlank { "Android" }
        maker.isBlank() ||
            model.startsWith(maker, ignoreCase = true) -> model
        else -> "$maker $model"
    }
}

/** Sign-in WebView UA: same mobile-Chrome shape as before (no
 *  WebView "wv" token, so Google serves the full-size sign-in),
 *  but carrying this phone's real Android release + model, so the
 *  Google session/device label matches the phone in hand. */
private fun youTubeSignInUserAgent(): String {
    fun clean(v: String, fallback: String): String =
        v.replace(Regex("[^A-Za-z0-9 ._-]"), " ")
            .replace(Regex("\\s+"), " ").trim()
            .ifBlank { fallback }
    val release = clean(Build.VERSION.RELEASE.orEmpty(), "14")
    val model = clean(Build.MODEL.orEmpty(), "Android")
    return "Mozilla/5.0 (Linux; Android $release; $model) " +
        "AppleWebKit/537.36 (KHTML, like Gecko) " +
        "Chrome/126.0.0.0 Mobile Safari/537.36"
}

/** Connect YouTube inside THEMIS: full-screen WebView straight to
 *  Google's sign-in page (never the YouTube home tiny sign-in bar,
 *  never the YouTube app). Mobile UA (no WebView "wv" token, no
 *  desktop UA) + wide viewport so the page renders full-size.
 *  Cookies persist; signed-in is detected from the YouTube session
 *  cookies once sign-in lands back on youtube.com. */
@Composable
fun YouTubeConnectScreen(onClose: () -> Unit) {
    val ctx = LocalContext.current
    var blocked by remember { mutableStateOf(false) }
    var signedIn by remember { mutableStateOf(OnDeviceResolver.hasAuthCookies()) }
    var loading by remember { mutableStateOf(true) }
    Column(Modifier.fillMaxSize().background(Color.Black)
        .navigationBarsPadding()
        .testTag("youtube_connect")) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically) {
            SolidCircleButton(KubaiIcons.X, "Close", size = 44,
                iconSize = 20) { onClose() }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text("Connect YouTube", color = Color.White, fontSize = 18.sp,
                    fontWeight = FontWeight.Bold)
                Text(when {
                        signedIn -> "Connected — you're signed in"
                        loading -> "Loading sign-in…"
                        else -> "Sign in without leaving THEMIS"
                    }, color = Dim, fontSize = 13.sp,
                    modifier = Modifier.testTag("youtube_connect_state"))
            }
            PillBtn("Done", active = true) { onClose() }
        }
        if (signedIn) {
            Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)
                .clip(RoundedCornerShape(14.dp)).background(Card)
                .padding(horizontal = 16.dp, vertical = 12.dp)
                .testTag("youtube_signed_in")) {
                Text("YouTube connected.",
                    color = Color.White, fontSize = 14.sp,
                    fontWeight = FontWeight.Medium)
            }
        }
        if (blocked) {
            Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                Text("Google blocked sign-in in this view.",
                    color = Color.White, fontWeight = FontWeight.Medium)
                Spacer(Modifier.height(8.dp))
                PillBtn("Continue in in-app browser", active = true,
                    modifier = Modifier.fillMaxWidth()) {
                    openInAppBrowser(ctx,
                        "https://accounts.google.com/ServiceLogin" +
                            "?service=youtube&continue=https://www.youtube.com/")
                }
                Spacer(Modifier.height(8.dp))
            }
        }
        AndroidView(factory = { c ->
            WebView(c).apply {
                layoutParams = android.view.ViewGroup.LayoutParams(
                    android.view.ViewGroup.LayoutParams.MATCH_PARENT,
                    android.view.ViewGroup.LayoutParams.MATCH_PARENT)
                setBackgroundColor(android.graphics.Color.WHITE)
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                // Full-size mobile page, never tiny desktop rendering.
                settings.useWideViewPort = true
                settings.loadWithOverviewMode = true
                settings.textZoom = 100
                settings.builtInZoomControls = false
                settings.displayZoomControls = false
                settings.setSupportZoom(false)
                settings.userAgentString = youTubeSignInUserAgent()
                CookieManager.getInstance().setAcceptCookie(true)
                CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)
                webChromeClient = WebChromeClient()
                webViewClient = object : WebViewClient() {
                    override fun onPageStarted(view: WebView?, url: String?,
                                               favicon: android.graphics.Bitmap?) {
                        loading = true
                    }
                    override fun onPageFinished(view: WebView?, url: String?) {
                        loading = false
                        val u = url.orEmpty()
                        if (u.contains("disallowed") ||
                            u.contains("signin/rejected")) blocked = true
                        CookieManager.getInstance().flush()
                        // Signed-in truth: YouTube session cookies.
                        val cookies = CookieManager.getInstance()
                            .getCookie("https://www.youtube.com").orEmpty()
                        if (cookies.contains("SAPISID") ||
                            cookies.contains("LOGIN_INFO") ||
                            cookies.contains("__Secure-3PAPISID")) {
                            if (!signedIn) {
                                // Auth state just changed: cached
                                // anonymous URLs and negative-cache
                                // failures must not block the first
                                // signed resolve.
                                OnDeviceResolver.clearCaches()
                                PlaybackDiag.signedIn = true
                                PlaybackDiag.save(ctx)
                            }
                            signedIn = true
                        }
                        Api.logProof("youtube connect url=" +
                            u.substringBefore("?") + " signedIn=$signedIn")
                    }
                }
                // Straight to the full sign-in page.
                loadUrl("https://accounts.google.com/ServiceLogin" +
                    "?service=youtube&continue=https://www.youtube.com/")
            }
        }, modifier = Modifier.weight(1f).fillMaxWidth()
            .testTag("youtube_webview"))
    }
}

/** Mini-player, iPhone contract: tap anywhere on the bar opens
 *  the full player; swipe left = next, swipe right = previous;
 *  ONLY the prev/play/next controls touch playback. Controls are
 *  exact-size boxes, not IconButtons: Material3 IconButton
 *  enforces a 48dp minimum touch target, so the old 36/42dp
 *  buttons carried invisible 48dp hit areas overlapping the bar
 *  -- taps meant for the bar landed on pause. */
@Composable
fun MiniPlayer(t: Track, playing: Boolean,
               progressProvider: () -> Float,
               onOpen: () -> Unit, onToggle: () -> Unit,
               onPrev: () -> Unit, onNext: () -> Unit,
               onDjSwitch: (() -> Unit)? = null,
               liked: Boolean = false,
               onLike: () -> Unit = {}) {
    val haptics = LocalHapticFeedback.current
    var dragX by remember(t.videoId) { mutableStateOf(0f) }
    // Bundle202 (Excel): build188 miniplayer pill exact --
    // deep cover tint, radius 10, inset 10, glass tint
    // translucent alpha 0.86 lighten 0.10 + hairline,
    // Classic solid. Controls/stationing unchanged.
    val tint = deepTint(rememberCoverColor(
        LocalImports.coverUri(t.videoId) ?: Downloads.coverUri(t.videoId)
            ?: t.art(240)))
    val miniShape = RoundedCornerShape(10.dp)
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 10.dp)
            .shadow(16.dp, miniShape)
            .clip(miniShape)
            .background(ThemisAppearance.miniFill188(tint))
            .border(1.dp, ThemisAppearance.miniBorder188(), miniShape)
            // Bar tap is detectTapGestures (no indication), so the
            // press feel is explicit: a 0.99 settle, no haptic
            // (iPhone mini bar is PlainHit; its controls haptic).
            .pressFeedback(pressedScale = 0.99f, haptic = false)
            .offset { IntOffset(dragX.toInt(), 0) }
            .pointerInput(t.videoId) {
                detectTapGestures { onOpen() }
            }
            // Tap is pointerInput (drag coexists); expose the same
            // action to accessibility/tests as a real OnClick.
            .semantics { onClick { onOpen(); true } }
            .pointerInput(t.videoId) {
                // iPhone MainTabs:632: 30pt minimum, commit past
                // 40pt, light haptic. Cap is dp, not raw px (the
                // old 96px cap shrank on dense screens).
                val threshold = 40.dp.toPx()
                val cap = 96.dp.toPx()
                detectHorizontalDragGestures(
                    onDragEnd = {
                        when {
                            dragX < -threshold -> {
                                haptics.performHapticFeedback(
                                    HapticFeedbackType.LongPress)
                                onNext()
                            }
                            dragX > threshold -> {
                                haptics.performHapticFeedback(
                                    HapticFeedbackType.LongPress)
                                onPrev()
                            }
                        }
                        dragX = 0f
                    },
                    onDragCancel = { dragX = 0f },
                ) { change, amount ->
                    change.consume()
                    dragX = (dragX + amount).coerceIn(-cap, cap)
                }
            }
            .testTag("mini_player"),
    ) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Cover(LocalImports.coverUri(t.videoId)
            ?: Downloads.coverUri(t.videoId) ?: t.art(240),
                Modifier.size(44.dp), radius = 8, desc = t.title,
                trimBars = true,
                fallbacks = t.artFallbacks())
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f).widthIn(min = 72.dp)) {
                Text(t.title, color = Color.White, maxLines = 1,
                    fontSize = 15.5.sp, lineHeight = 19.sp,
                    fontWeight = FontWeight.Medium,
                    softWrap = false,
                    overflow = TextOverflow.Ellipsis)
                Text(t.displayArtist,
                    color = Color.White.copy(alpha = 0.75f), maxLines = 1,
                    fontSize = 13.5.sp, lineHeight = 17.sp,
                    softWrap = false,
                    overflow = TextOverflow.Ellipsis)
            }
            // Loading wave-bars removed (Excel 2026-12-23, iOS build166 twin):
            // miniplayer always shows play/pause transport, no wave beside it.
            // DJ wave badge B, CENTER placement (Excel final
            // 2026-12-22: style B white circle + black wave,
            // placement center = the before-edge-move spot,
            // ahead of the prev/play/next group). Wave icon
            // only, NO "DJ" text/label. Tap = DJ Switch (song
            // switches, Brian talks again, stay on this
            // screen). Hidden until DjSession unlocks, same
            // gate as player pill.
            if (ThemisFlags.DJ_ENABLED && DjSession.pillUnlocked &&
                onDjSwitch != null) {
                Box(Modifier.touch48().pressFeedback(0.88f)
                    .buttonSemantics("DJ switch")
                    .clickable { onDjSwitch() }.testTag("mini_dj_btn"),
                    Alignment.Center) {
                    Box(Modifier.size(36.dp).clip(CircleShape)
                        .background(Color.White), Alignment.Center) {
                        Image(painterResource(R.drawable.themis_wave_logo),
                            contentDescription = null,
                            colorFilter = ColorFilter.tint(Color.Black),
                            modifier = Modifier.size(width = 22.dp,
                                height = 15.dp))
                    }
                }
            }
            // Bundle203: heart replaces previous in the mini
            // (previous stays on swipe-right + full player).
            Box(Modifier.touch48().pressFeedback(0.88f)
                .clip(CircleShape)
                .buttonSemantics(if (liked) "Unlike" else "Like")
                .clickable { onLike() }.testTag("mini_like"),
                Alignment.Center) {
                MorphGlyph(active = liked, swell = 1.3f,
                    iconFor = { if (it) KubaiIcons.HeartFilled
                        else KubaiIcons.Heart },
                    desc = null, tint = Color.White, sizeDp = 21)
            }
            Box(Modifier.touch48().pressFeedback(0.90f)
                .clip(CircleShape)
                .buttonSemantics(if (playing) "Pause" else "Play")
                .clickable { onToggle() }.testTag("mini_toggle"),
                Alignment.Center) {
                MorphGlyph(active = playing, swell = 1.14f,
                    iconFor = { if (it) KubaiIcons.PauseFilled
                        else KubaiIcons.PlayFilled },
                    desc = null, tint = Color.White, sizeDp = 24)
            }
            Box(Modifier.touch48().pressFeedback(0.88f)
                .clip(CircleShape).buttonSemantics("Next")
                .clickable { onNext() }.testTag("mini_next"),
                Alignment.Center) {
                Icon(KubaiIcons.SkipForwardFilled, null,
                    tint = Color.White,
                    modifier = Modifier.size(20.dp))
            }
        }
        // Progress at the bottom edge (pre-197 card).
        // Lane C: position read isolated in MiniProgressBar
        // so the 500ms tick recomposes only this 3dp bar,
        // not the root / whole miniplayer.
        MiniProgressBar(progressProvider)
    }
}

/** Only reader of the 500ms position tick in the miniplayer. */
@Composable
fun MiniProgressBar(progressProvider: () -> Float) {
    val progress = progressProvider()
    Box(Modifier.fillMaxWidth()
        .height(3.dp).clip(RoundedCornerShape(99.dp))
        .background(Color.White.copy(alpha = 0.22f))
        .testTag("mini_progress")) {
        Box(Modifier.fillMaxWidth(progress.coerceIn(0f, 1f)).height(3.dp)
            .clip(RoundedCornerShape(99.dp))
            .background(Color.White))
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun TrackRow(
    t: Track, actions: Actions, onClick: () -> Unit,
    subtitle: String? = null, rank: Int? = null,
) {
    val ctx = LocalContext.current
    var menu by remember { mutableStateOf(false) }
    var addToPlaylist by remember { mutableStateOf(false) }
    var shareSheet by remember { mutableStateOf(false) }
    val isCurrent = t.videoId != null && t.videoId == actions.currentVideoId
    val downloadRecords by Downloads.records.collectAsState()
    val download = downloadRecords.firstOrNull { it.key == t.videoId }
    // iPhone row gestures: swipe right to add to queue (row slides,
    // Queue pill fades in, past 56dp it queues and snaps back) and
    // press-and-hold anywhere on the row for the song menu. The
    // horizontal drag waits for horizontal slop, so vertical list
    // scrolling is untouched.
    var dragX by remember(t.videoId, t.id) { mutableStateOf(0f) }
    var suppressClickUntil by remember(t.videoId, t.id) {
        mutableStateOf(0L)
    }
    Box(Modifier.fillMaxWidth()) {
        if (dragX > 12f) {
            Row(
                Modifier.align(Alignment.CenterStart)
                    .padding(start = 12.dp)
                    .clip(RoundedCornerShape(99.dp)).background(Highlight)
                    .padding(horizontal = 10.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(KubaiIcons.ListPlus, null, tint = Color.White,
                    modifier = Modifier.size(14.dp))
                Spacer(Modifier.width(5.dp))
                Text("Queue", color = Color.White, fontSize = 12.sp,
                    fontWeight = FontWeight.Medium)
            }
        }
    Row(
        Modifier.fillMaxWidth()
            .offset { IntOffset(dragX.toInt(), 0) }
            .background(Color.Black)
            .combinedClickable(
                onClick = {
                    if (System.currentTimeMillis() >=
                        suppressClickUntil) onClick()
                },
                onLongClick = { menu = true },
            )
            .pointerInput(t.videoId, t.id) {
                // Direction-locked swipe-to-queue (0.4.9).
                // detectHorizontalDragGestures raced the list: a
                // natural diagonal up-right scroll crossed horizontal
                // slop first, the row consumed it, and the list
                // never scrolled -- search felt stuck until a
                // straighter second drag. Now the row only accepts
                // the gesture when movement past slop is clearly
                // rightward (x > 2*|y|); anything vertical/diagonal
                // is never consumed, so the LazyColumn always wins
                // a scroll. Right only, like iPhone.
                val threshold = 56.dp.toPx()
                val cap = 110.dp.toPx()
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    val downAtMs = down.uptimeMillis
                    var lastAtMs = downAtMs
                    var overX = 0f
                    val slop = awaitTouchSlopOrCancellation(down.id) { change, over ->
                        if (over.x > 0f &&
                            over.x > kotlin.math.abs(over.y) * 2f) {
                            change.consume()
                            overX = over.x
                        }
                    }
                    if (slop != null) {
                        dragX = overX.coerceIn(0f, cap)
                        val completed = horizontalDrag(slop.id) { change ->
                            lastAtMs = change.uptimeMillis
                            val amount = change.position.x -
                                change.previousPosition.x
                            if (dragX > 0f || amount > 0f) {
                                change.consume()
                                dragX = (dragX + amount).coerceIn(0f, cap)
                            }
                        }
                        if (completed) {
                            if (dragX > 12f) suppressClickUntil =
                                System.currentTimeMillis() + 400
                            // iPhone Theme:479 also queues a flick:
                            // predictedEndTranslation > 120 even
                            // when the finger lifted before 56pt.
                            // Same idea: past 24dp and faster than
                            // 800dp/s rightward queues too.
                            val elapsedMs = (lastAtMs - downAtMs)
                                .coerceAtLeast(1L)
                            val flick = dragX > 24.dp.toPx() &&
                                dragX / elapsedMs * 1000f >
                                    800.dp.toPx()
                            if (dragX > threshold || flick)
                                actions.addToQueue(t)
                        }
                        dragX = 0f
                    }
                }
            }
            // Row token (bundle182): 64 pitch = 48 cover + 8/8,
            // margin 16, cover-to-text gap 12.
            .padding(horizontal = 16.dp, vertical = 8.dp)
            .testTag("track_${t.videoId ?: t.id}"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (rank != null) {
            Text("$rank", color = Dim, fontSize = 15.sp,
                fontWeight = FontWeight.Bold,
                modifier = Modifier.width(28.dp)
                    .testTag("track_rank_$rank"))
        }
        Cover(LocalImports.coverUri(t.videoId)
            ?: Downloads.coverUri(t.videoId) ?: t.art(240),
            Modifier.size(48.dp), radius = 8, desc = t.title,
            trimBars = true,
            fallbacks = t.artFallbacks())
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(t.title, color = Color.White, maxLines = 1,
                    // Bundle182 row scale: 16/500 title, 14 meta.
                    style = MaterialTheme.typography.titleMedium
                        .copy(fontSize = 16.sp, lineHeight = 20.sp),
                    overflow = TextOverflow.Ellipsis)
            }
            Text(subtitle ?: t.displayArtist, color = Dim,
                maxLines = 1,
                style = MaterialTheme.typography.bodyMedium,
                overflow = TextOverflow.Ellipsis)
        }
        // Playing wave on the RIGHT like iPhone (Excel 2026-12-21);
        // was left of title. TrackRow serves search/playlist/all rows.
        if (isCurrent) {
            WavyLoader(Modifier.padding(start = 8.dp, end = 2.dp)
                .testTag("playing_wave_right"))
        }
        // Fixed 44dp status slot, always composed (0.5.8): liked /
        // download state used to insert into a zero-width slot and
        // the three-dots row visibly expanded on download.
        Box(Modifier.width(44.dp).testTag("track_status_slot"),
            contentAlignment = Alignment.CenterEnd) {
            Row(verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.End) {
                if (t.videoId in actions.likedIds) {
                    Icon(KubaiIcons.HeartFilled, "Liked",
                        tint = Color.White,
                        modifier = Modifier.size(16.dp))
                }
                when (download?.status) {
                    DownloadStatus.DONE -> Icon(KubaiIcons.Download,
                        "Downloaded", tint = Color.White,
                        modifier = Modifier.size(16.dp)
                            .testTag("downloaded_${t.videoId}"))
                    DownloadStatus.DOWNLOADING, DownloadStatus.QUEUED ->
                        Text(
                            if (download.status ==
                                DownloadStatus.DOWNLOADING)
                                "${download.percent}%" else "Queued",
                            color = Dim, fontSize = 11.sp,
                            fontWeight = FontWeight.Medium, maxLines = 1,
                            modifier = Modifier
                                .testTag("downloading_${t.videoId}"))
                    DownloadStatus.PAUSED, DownloadStatus.ERROR ->
                        Icon(KubaiIcons.Download, "Download paused",
                            tint = Dim.copy(alpha = 0.6f),
                            modifier = Modifier.size(16.dp))
                    null -> {}
                }
            }
        }
        Box {
            IconButton(onClick = { menu = true },
                Modifier.testTag("track_more_${t.videoId ?: t.id}")) {
                Icon(KubaiIcons.MoreVertical,
                        "More options for ${t.title}",
                        tint = Dim.copy(alpha = 0.6f),
                    modifier = Modifier.size(20.dp))
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false },
                containerColor = ThemisAppearance.menuFill(CardRaised), shape = RoundedCornerShape(16.dp)) {
                // Bundle187: single Share row first (glass sheet in
                // Glass, flat in Classic via sheetFill); copy/send/
                // artwork/lyrics live inside Share.
                if (!LocalImports.isLocal(t.videoId))
                DropdownMenuItem(text = { Text("Share", color = Color.White) },
                    onClick = { menu = false; shareSheet = true })
                DropdownMenuItem(text = { Text("Play next", color = Color.White) },
                    onClick = { menu = false; actions.playNext(t) })
                DropdownMenuItem(text = { Text("Add to queue", color = Color.White) },
                    onClick = { menu = false; actions.addToQueue(t) })
                if (!LocalImports.isLocal(t.videoId)) {
                DropdownMenuItem(text = { Text("Add to playlist", color = Color.White) },
                    onClick = { menu = false; addToPlaylist = true })
                DownloadMenuItem(t, download, actions) { menu = false }
                DropdownMenuItem(
                    text = { Text(if (t.videoId in actions.likedIds) "Unlike" else "Like",
                        color = Color.White) },
                    onClick = { menu = false; actions.toggleLike(t) },
                )
                DropdownMenuItem(text = { Text("Go to artist", color = Color.White) },
                    onClick = { menu = false; actions.openArtist(t.displayArtist) })
                }
            }
        }
    }
    }
    if (addToPlaylist) AddToPlaylistSheet(t, actions) { addToPlaylist = false }
    if (shareSheet) ShareSheet(t, actions, startAtPoster = true) { shareSheet = false }
}

/** Copy a THEMIS share link (never the YouTube source). */
fun copyLink(ctx: android.content.Context, link: String) {
    val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE)
        as android.content.ClipboardManager
    cm.setPrimaryClip(android.content.ClipData.newPlainText("THEMIS link", link))
    android.widget.Toast.makeText(ctx, "Link copied", android.widget.Toast.LENGTH_SHORT).show()
}

fun shareText(ctx: android.content.Context, text: String) {
    val intent = Intent(Intent.ACTION_SEND).apply {
        type = "text/plain"
        putExtra(Intent.EXTRA_TEXT, text)
    }
    ctx.startActivity(Intent.createChooser(intent, "Share"))
}

/**
 * Add to playlist, as a bottom sheet in the speed-sheet shape
 * (iPhone parity): title + Done, explicit full-width 56dp rows that
 * are real tap targets, checkmark on the row just added. Create-new
 * is the prominent white button at the top, never buried under the
 * list. Same endpoints as iOS: GET library, POST playlists,
 * POST playlists/{id}/tracks.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AddToPlaylistSheet(track: Track, actions: Actions, onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    var playlists by remember { mutableStateOf<List<PlaylistSummary>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    var busyId by remember { mutableStateOf<String?>(null) }
    var addedId by remember { mutableStateOf<String?>(null) }
    var creating by remember { mutableStateOf(false) }
    var newName by remember { mutableStateOf("") }
    var createBusy by remember { mutableStateOf(false) }
    val nameFocus = remember { FocusRequester() }
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    fun load() {
        loading = true; error = ""
        scope.launch {
            runCatching {
                val o = Api.get("library")
                val own = o.optJSONArray("playlists").playlists()
                val shared = o.optJSONArray("shared").playlists()
                    .filter { it.collab }
                (own + shared).distinctBy { it.id }
                    .filter { it.id.isNotBlank() }
            }.onSuccess { playlists = it }
                .onFailure {
                    error = (it as? ApiException)?.message
                        ?: "Could not load your playlists."
                }
            loading = false
        }
    }
    LaunchedEffect(track.videoId) { load() }
    LaunchedEffect(creating) {
        if (creating) runCatching { nameFocus.requestFocus() }
    }

    suspend fun addTo(id: String, name: String): Boolean {
        val body = JSONObject()
            .put("video_id", track.videoId ?: "")
            .put("title", track.title)
            .put("artist", track.displayArtist)
        track.album?.takeIf { it.isNotBlank() }?.let { body.put("album", it) }
        track.durationMs?.let { body.put("duration_ms", it) }
        return runCatching { Api.post("playlists/$id/tracks", body) }
            .onSuccess {
                addedId = id
                actions.toast("Added to $name")
            }
            .onFailure {
                error = (it as? ApiException)?.message
                    ?: "Could not add to $name. Try again."
            }.isSuccess
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        // Bundle195 glass match: add-to-playlist sheet uses
        // the exact ... menu material (menuFill #1A1A1A@0.82
        // in Glass, solid CardRaised in Classic), same as the
        // track-actions panel -- was solid sheetFill, so the
        // two surfaces read as different materials.
        containerColor = ThemisAppearance.menuFill(CardRaised),
        contentColor = Color.White,
        // Dim the screen behind the sheet so the sheet reads as
        // the foreground surface (explicit, not theme-default).
        scrimColor = Color.Black.copy(alpha = 0.62f),
        dragHandle = {
            Box(
                Modifier.padding(top = 10.dp).size(width = 36.dp, height = 4.dp)
                    .clip(RoundedCornerShape(99.dp))
                    .background(Color.White.copy(alpha = 0.25f)))
        },
        modifier = Modifier.testTag("add_playlist_sheet"),
    ) {
        // Bundle189: no nav/bottom pad here -- SheetDockFooter
        // (mini + tab row) is the sheet bottom and carries the
        // navigation-bar inset inside the tab bar.
        Column(Modifier.fillMaxWidth().imePadding()) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text("Add to playlist", color = Color.White, fontSize = 18.sp,
                    fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                TextButton(onClick = onDismiss,
                    modifier = Modifier.testTag("add_playlist_done")) {
                    Text("Done", color = Color.White,
                        fontWeight = FontWeight.Medium)
                }
            }
            Row(Modifier.fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Cover(track.art(240), Modifier.size(46.dp), radius = 8,
                    desc = track.title)
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text(track.title, color = Color.White, fontSize = 15.sp,
                        fontWeight = FontWeight.Medium, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                    Text(track.displayArtist, color = Dim, fontSize = 13.sp,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
            // Create new: prominent, first, full width, white.
            Box(
                Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)
                    .height(56.dp).clip(RoundedCornerShape(16.dp))
                    .background(Color.White)
                    .clickable { creating = !creating }
                    .testTag("add_playlist_create"),
                Alignment.Center,
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(KubaiIcons.Plus, null, tint = Color.Black,
                        modifier = Modifier.size(22.dp))
                    Spacer(Modifier.width(8.dp))
                    Text("Create new playlist", color = Color.Black,
                        fontSize = 16.sp, fontWeight = FontWeight.Bold)
                }
            }
            if (creating) {
                Row(Modifier.fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    ThemisOutlinedTextField(
                        newName, { newName = it }, singleLine = true,
                        placeholder = { Text("Playlist name") },
                        modifier = Modifier.weight(1f)
                            .focusRequester(nameFocus)
                            .testTag("add_playlist_new_name"),
                    )
                    Spacer(Modifier.width(10.dp))
                    Box(
                        Modifier.height(52.dp)
                            .clip(RoundedCornerShape(14.dp))
                            .background(
                                if (newName.isBlank() || createBusy)
                                    Highlight else Color.White)
                            .clickable(enabled = newName.isNotBlank() && !createBusy) {
                                val name = newName.trim()
                                createBusy = true; error = ""
                                scope.launch {
                                    val created = runCatching {
                                        val o = Api.post("playlists",
                                            JSONObject().put("name", name))
                                        val root = o.optJSONObject("playlist") ?: o
                                        PlaylistSummary.from(root)
                                            .takeIf { it.id.isNotBlank() }
                                    }.getOrNull()
                                    // Create response shape varies; fall
                                    // back to the library row by name.
                                    val target = created ?: runCatching {
                                        Api.get("library")
                                            .optJSONArray("playlists").playlists()
                                            .lastOrNull {
                                                it.name.equals(name, true) &&
                                                    it.id.isNotBlank()
                                            }
                                    }.getOrNull()
                                    createBusy = false
                                    if (target == null) {
                                        error = "Playlist created, but it " +
                                            "did not come back. Open Library " +
                                            "and add the song there."
                                        load()
                                    } else if (addTo(target.id, target.name)) {
                                        onDismiss()
                                    }
                                }
                            }
                            .padding(horizontal = 18.dp)
                            .testTag("add_playlist_create_go"),
                        Alignment.Center,
                    ) {
                        Text(if (createBusy) "Creating…" else "Create",
                            color = if (newName.isBlank() || createBusy)
                                Dim else Color.Black,
                            fontWeight = FontWeight.Bold)
                    }
                }
            }
            if (error.isNotBlank()) {
                Text(error, color = Dim, fontSize = 13.sp,
                    modifier = Modifier.fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 6.dp)
                        .testTag("add_playlist_error"))
            }
            when {
                loading -> Box(Modifier.fillMaxWidth().padding(vertical = 24.dp),
                    Alignment.Center) { WavyLoader() }
                playlists.isEmpty() -> Text(
                    "No playlists yet — create your first one above.",
                    color = Dim, fontSize = 14.sp,
                    modifier = Modifier.fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 16.dp))
                else -> LazyColumn(
                    Modifier.fillMaxWidth().heightIn(max = 300.dp)
                        .testTag("add_playlist_list")) {
                    items(playlists, key = { it.id }) { p ->
                        Row(
                            Modifier.fillMaxWidth().height(56.dp)
                                .clickable(enabled = busyId == null) {
                                    busyId = p.id; error = ""
                                    scope.launch {
                                        val ok = addTo(p.id, p.name)
                                        busyId = null
                                        if (ok) onDismiss()
                                    }
                                }
                                .padding(horizontal = 16.dp)
                                .testTag("add_playlist_row_${p.id}"),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            PlaylistCover(
                                seed = "playlist:${p.id}:${p.name}", name = p.name,
                                modifier = Modifier.size(42.dp), radius = 9,
                                customCover = p.cover, preset = p.preset)
                            Spacer(Modifier.width(12.dp))
                            Column(Modifier.weight(1f)) {
                                Text(p.name, color = Color.White,
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.Medium,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis)
                                Text("${p.count} songs" +
                                    if (p.collab) " · shared" else "",
                                    color = Dim, fontSize = 12.sp)
                            }
                            if (addedId == p.id) Icon(KubaiIcons.Check,
                                "Added", tint = Color.White,
                                modifier = Modifier.size(20.dp))
                            else if (busyId == p.id) WavyLoader()
                        }
                    }
                }
            }
            // Bundle189: sheet covers the root dock, so it
            // carries its own -- mini + tab row, tab tap
            // dismisses + switches.
            SheetDockFooter(actions, onDismiss)
        }
    }
}


/**
 * Up Next as a bottom sheet in the add-to-playlist shape -- the
 * Android-distinct equivalent of the iOS Liquid Glass sheet:
 * CardRaised (0xFF242424) following Appearance (Glass lightly
 * translucent, Classic opaque), B/W, custom drag handle, Done.
 * No dynamic colour (the scheme is fixed
 * darkColorScheme, never Material You). Same content as iOS:
 * now-playing header, UP NEXT count + CLEAR, tap a row to play it,
 * X removes it. (Drag reorder is iOS-only for now.)
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun QueueSheet(player: PlayerUi, actions: Actions, onDismiss: () -> Unit) {
    val haptics = LocalHapticFeedback.current
    // iPhone QueueSheet: presentationDetents([.medium, .large]) --
    // opens half-height, drag up to expand, drag down to dismiss.
    val sheetState = rememberModalBottomSheetState(
        skipPartiallyExpanded = false)
    val now = player.current
    val rest = player.queue.drop(player.index + 1)
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = ThemisAppearance.sheetFill(CardRaised),
        contentColor = Color.White,
        dragHandle = {
            Box(
                Modifier.padding(top = 10.dp).size(width = 36.dp, height = 4.dp)
                    .clip(RoundedCornerShape(99.dp))
                    .background(Color.White.copy(alpha = 0.25f)))
        },
        scrimColor = Color.Black.copy(alpha = 0.62f),
        modifier = Modifier.testTag("queue_sheet"),
    ) {
        // Bundle189: SheetDockFooter is the sheet bottom
        // (mini + tab row; tab tap dismisses, closes the full
        // player underneath, and switches).
        Column(Modifier.fillMaxWidth()) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text("Up next", color = Color.White, fontSize = 18.sp,
                    fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                TextButton(onClick = onDismiss,
                    modifier = Modifier.testTag("queue_done")) {
                    Text("Done", color = Color.White,
                        fontWeight = FontWeight.Medium)
                }
            }
            if (now != null) {
                Row(Modifier.fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Cover(now.art(240), Modifier.size(46.dp), radius = 8,
                        desc = now.title)
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text(now.title, color = Color.White, fontSize = 15.sp,
                            fontWeight = FontWeight.Medium, maxLines = 1,
                            overflow = TextOverflow.Ellipsis)
                        Text(now.displayArtist, color = Dim, fontSize = 13.sp,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    WavyLoader()
                }
                Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp)
                    .height(1.dp).background(Color.White.copy(alpha = 0.08f)))
            }
            Row(Modifier.fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text("UP NEXT  ${rest.size}", color = Dim, fontSize = 11.sp,
                    fontWeight = FontWeight.Medium, letterSpacing = 1.7.sp,
                    modifier = Modifier.weight(1f))
                if (rest.size > 1) {
                    Text("RESHUFFLE", color = Dim, fontSize = 11.sp,
                        fontWeight = FontWeight.Medium, letterSpacing = 1.2.sp,
                        modifier = Modifier.clickable {
                            // Bundle198 reshuffle: shuffle only
                            // upcoming; current + history stay.
                            val from = player.index + 1
                            val shuffled = spaceArtists(rest.shuffled(),
                                listOfNotNull(player.current?.displayArtist))
                            player.queue =
                                player.queue.take(from) + shuffled
                            val c = player.controller
                            if (c != null) {
                                (player.queue.size - 1 downTo from)
                                    .forEach { c.removeMediaItem(it) }
                                c.addMediaItems(
                                    shuffled.map { mediaItemOf(it) })
                            }
                            actions.toast("Queue reshuffled")
                        }.padding(8.dp).testTag("queue_reshuffle"))
                }
                if (rest.isNotEmpty()) {
                    Text("CLEAR", color = Dim, fontSize = 11.sp,
                        fontWeight = FontWeight.Medium, letterSpacing = 1.2.sp,
                        modifier = Modifier.clickable {
                            // iOS clearQueue: drop everything after the
                            // current track, keep playing it.
                            val from = player.index + 1
                            (player.queue.size - 1 downTo from).forEach {
                                player.controller?.removeMediaItem(it)
                            }
                            player.queue = player.queue.take(from)
                        }.padding(8.dp).testTag("queue_clear"))
                }
            }
            if (rest.isEmpty()) {
                Text("Nothing up next — songs you queue will show here.",
                    color = Dim, fontSize = 14.sp,
                    modifier = Modifier.fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 16.dp))
            } else {
                // 0.5.56 queue reorder rewrite (iOS native
                // List onMove feel): animateItem placement so
                // neighbours slide instead of jumping,
                // per-row measured heights, while-loop swaps
                // (a fast drag crosses many rows in one
                // event), edge auto-scroll, unique occurrence
                // keys (duplicate songs no longer collide),
                // lift scale + shadow on the dragged row, and
                // ONE gesture owner: long-press drag. Tap
                // plays, X removes -- swipe-dismiss and
                // combinedClickable no longer compete.
                var dragIndex by remember { mutableStateOf<Int?>(null) }
                var dragOffsetY by remember { mutableStateOf(0f) }
                var dragPointerY by remember { mutableStateOf(0f) }
                var edgeDir by remember { mutableIntStateOf(0) }
                val queueListState = rememberLazyListState()
                // Measured height per row key (rows are not
                // all one height; the old shared rowHeightPx
                // was overwritten by every row that composed).
                val rowHeights = remember {
                    mutableMapOf<String, Float>() }
                // Unique stable key per queue occurrence:
                // identity of the Track instance + occurrence
                // count among identical instances.
                val restKeys = remember(rest) {
                    queueOccurrenceKeys(rest)
                }
                // Latest keys for closures captured once
                // (auto-scroll effect, pointerInput): after a
                // swap the order changes and a captured list
                // maps rows to the wrong heights/indices.
                val latestRestKeys by rememberUpdatedState(restKeys)
                fun rowHeightAt(queueIndex: Int): Float {
                    val restIdx = queueIndex - player.index - 1
                    val key = latestRestKeys.getOrNull(restIdx)
                    return (key?.let { rowHeights[it] }
                        ?: 56f).coerceAtLeast(1f)
                }
                // Swap while the finger has crossed half of
                // each neighbour, however many that is.
                // Pure maths in QueueReorder.kt (tested).
                fun evaluateSwaps() {
                    val from = dragIndex ?: return
                    val result = evaluateQueueDrag(
                        dragIndex = from,
                        offsetY = dragOffsetY,
                        firstMovableIndex = player.index + 1,
                        queueSize = player.queue.size,
                        heightAt = ::rowHeightAt,
                    )
                    if (result.swaps.isEmpty()) return
                    val queue = player.queue.toMutableList()
                    result.swaps.forEach { (swapFrom, swapTo) ->
                        val moved = queue.removeAt(swapFrom)
                        queue.add(swapTo, moved)
                        player.controller
                            ?.moveMediaItem(swapFrom, swapTo)
                        haptics.performHapticFeedback(
                            HapticFeedbackType.TextHandleMove)
                    }
                    player.queue = queue
                    dragIndex = result.dragIndex
                    dragOffsetY = result.residualOffsetY
                }
                // Edge auto-scroll: finger held near the top
                // or bottom edge scrolls the list and keeps
                // swapping, like iOS List onMove.
                LaunchedEffect(edgeDir, dragIndex != null) {
                    if (edgeDir == 0 || dragIndex == null)
                        return@LaunchedEffect
                    while (edgeDir != 0 && dragIndex != null) {
                        val dy = edgeDir * 14f
                        // Only the CONSUMED scroll moves the
                        // row: at the list end scrollBy eats
                        // nothing, and adding the full dy
                        // anyway detached the row from the
                        // finger and kept swapping past the
                        // visible end (Lane A Dec30).
                        val consumed =
                            queueListState.scrollBy(dy)
                        dragOffsetY += consumed
                        evaluateSwaps()
                        delay(16)
                    }
                }
                LazyColumn(
                    state = queueListState,
                    modifier = Modifier.fillMaxWidth()
                        .heightIn(max = 560.dp)
                        .testTag("queue_list")) {
                    itemsIndexed(rest,
                        key = { restIndex, _ ->
                            restKeys.getOrNull(restIndex)
                                ?: "rest_$restIndex"
                        }) { restIndex, t ->
                        val i = restIndex + player.index + 1
                        val dragging = dragIndex == i
                        val rowKey = restKeys.getOrNull(restIndex)
                            ?: "rest_$restIndex"
                        // Current occurrence index for the
                        // pointerInput closure below: it is
                        // keyed by rowKey and never re-created,
                        // so a captured restIndex/i goes stale
                        // after the first swap (Lane A Dec30).
                        val currentQueueIndex by
                            rememberUpdatedState(i)
                        val currentRestIndex by
                            rememberUpdatedState(restIndex)
                        Row(
                            Modifier.fillMaxWidth()
                                // Neighbours slide; the dragged
                                // row must NOT placement-animate:
                                // its slot change is already
                                // compensated by dragOffsetY, so
                                // animating both double-counts
                                // and the row rubber-bands
                                // behind the finger.
                                .animateItem(
                                    placementSpec = if (dragging) null
                                    else tween<IntOffset>(220))
                                .zIndex(if (dragging) 1f else 0f)
                                .offset {
                                    IntOffset(0,
                                        if (dragging)
                                            dragOffsetY.toInt()
                                        else 0)
                                }
                                .graphicsLayer {
                                    if (dragging) {
                                        scaleX = 1.03f
                                        scaleY = 1.03f
                                        shadowElevation = 18f
                                    }
                                }
                                .background(
                                    if (dragging) Highlight
                                    else CardRaised)
                                .onSizeChanged {
                                    if (it.height > 0)
                                        rowHeights[rowKey] =
                                            it.height.toFloat()
                                }
                                .clickable {
                                    // This occurrence, not the
                                    // first identical instance:
                                    // the same song queued twice
                                    // jumped to the earlier copy.
                                    val at = i.takeIf {
                                        player.queue.getOrNull(it) === t
                                    } ?: player.queue
                                        .indexOfFirst { it === t }
                                    if (at >= 0) {
                                        // Queue tap preserve:
                                        // jump only, queue and
                                        // refill lane survive.
                                        player.controller
                                            ?.seekTo(at, 0L)
                                        player.controller?.play()
                                    }
                                }
                                // Keyed by occurrence, NOT
                                // index: keying by index
                                // restarted the gesture after
                                // the first swap.
                                .pointerInput(rowKey) {
                                    detectDragGesturesAfterLongPress(
                                        onDragStart = { start ->
                                            haptics.performHapticFeedback(
                                                HapticFeedbackType.LongPress)
                                            dragIndex =
                                                currentQueueIndex
                                                    .takeIf {
                                                        player.queue
                                                            .getOrNull(it) === t
                                                    } ?: player.queue
                                                        .indexOfFirst {
                                                            it === t }
                                                        .takeIf {
                                                            it >= 0 }
                                            dragOffsetY = 0f
                                            val info = queueListState
                                                .layoutInfo
                                                .visibleItemsInfo
                                                .firstOrNull {
                                                    it.index ==
                                                        currentRestIndex }
                                            dragPointerY =
                                                (info?.offset ?: 0) +
                                                    start.y
                                            edgeDir = 0
                                        },
                                        onDragEnd = {
                                            dragIndex = null
                                            dragOffsetY = 0f
                                            edgeDir = 0
                                        },
                                        onDragCancel = {
                                            dragIndex = null
                                            dragOffsetY = 0f
                                            edgeDir = 0
                                        },
                                    ) { change, amount ->
                                        change.consume()
                                        dragOffsetY += amount.y
                                        dragPointerY += amount.y
                                        val viewport =
                                            queueListState.layoutInfo
                                                .viewportEndOffset
                                                .toFloat()
                                        val edge = 64.dp.toPx()
                                        edgeDir = when {
                                            dragPointerY < edge -> -1
                                            viewport > 0 &&
                                                dragPointerY >
                                                    viewport - edge -> 1
                                            else -> 0
                                        }
                                        evaluateSwaps()
                                    }
                                }
                                .padding(horizontal = 16.dp,
                                    vertical = 6.dp)
                                .testTag("queue_$i"),
                            verticalAlignment =
                                Alignment.CenterVertically,
                        ) {
                            Cover(t.art(240), Modifier.size(44.dp),
                                radius = 8)
                            Spacer(Modifier.width(12.dp))
                            Column(Modifier.weight(1f)) {
                                Text(t.title, color = Color.White,
                                    maxLines = 1, fontSize = 15.sp,
                                    fontWeight = FontWeight.Medium,
                                    overflow = TextOverflow.Ellipsis)
                                Text(t.displayArtist, color = Dim,
                                    fontSize = 13.sp, maxLines = 1,
                                    overflow = TextOverflow.Ellipsis)
                            }
                            Icon(KubaiIcons.List,
                                "Drag to reorder",
                                tint = Dim,
                                modifier = Modifier.size(18.dp))
                            IconButton(onClick = {
                                // Remove THIS occurrence (see
                                // tap above).
                                val at = i.takeIf {
                                    player.queue.getOrNull(it) === t
                                } ?: player.queue
                                    .indexOfFirst { it === t }
                                if (at > player.index) {
                                    player.queue =
                                        player.queue.toMutableList()
                                            .apply { removeAt(at) }
                                    player.controller
                                        ?.removeMediaItem(at)
                                }
                            }) {
                                Icon(KubaiIcons.X, "Remove",
                                    tint = Dim,
                                    modifier = Modifier.size(18.dp))
                            }
                        }
                    }
                }
            }
            SheetDockFooter(actions, onDismiss)
        }
    }
}

@Composable
fun ScreenTitle(title: String, subtitle: String? = null, onBack: (() -> Unit)? = null) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (onBack != null) {
            SolidCircleButton(KubaiIcons.ChevronLeft, "Back",
                size = 42, iconSize = 20,
                modifier = Modifier.testTag("screen_back")) { onBack() }
            Spacer(Modifier.width(12.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(title, color = Color.White, fontSize = 32.sp, lineHeight = 36.sp,
                fontWeight = FontWeight.Bold, letterSpacing = (-0.5).sp,
                maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (subtitle != null) Text(subtitle, color = Dim, fontSize = 14.sp)
        }
    }
}

@Composable
fun LoadingOrError(loading: Boolean, error: String, retry: () -> Unit) {
    if (loading) {
        Column(Modifier.fillMaxWidth()) {
            // iOS SkeletonTracks: 7 rows, fading down.
            repeat(7) { i ->
                RowSkeleton(index = i, last = i == 6)
            }
        }
    } else if (error.isNotBlank()) {
        Column(Modifier.fillMaxWidth().padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            Text(error, color = Dim)
            Spacer(Modifier.height(12.dp))
            PillBtn("Retry", active = true) { retry() }
        }
    }
}


/** One Home chart row (THEMIS / global / country). Square covers,
 *  white rank badge, B/W revamp style. Tap plays the row queue from
 *  that song; chart items without a video_id resolve through search
 *  first and play the top match. Empty rows never reach here:
 *  Api.chartsHome drops them. */
@Composable
fun ChartRowSection(row: ChartRow, actions: Actions) {
    val scope = rememberCoroutineScope()
    var resolving by remember { mutableStateOf<String?>(null) }
    val playable = row.items.filter { it.track.playable }
    fun tap(item: ChartItem) {
        val t = item.track
        if (t.playable) {
            val idx = playable.indexOfFirst { it.track.videoId == t.videoId }
            actions.playQueue(playable.map { it.track }, idx.coerceAtLeast(0))
            return
        }
        if (resolving != null) return
        resolving = "${row.key}:${item.rank}"
        actions.toast("Finding ${t.title}\u2026")
        scope.launch {
            val found = runCatching {
                Api.search("${t.title} ${t.displayArtist}")
                    .optJSONArray("results").tracks()
            }.getOrNull().orEmpty()
            resolving = null
            if (found.isNotEmpty()) actions.playQueue(found, 0)
            else actions.toast("Could not find ${t.title} on THEMIS")
        }
    }
    val subtitle = when (row.key) {
        "themis" -> "Most played on THEMIS in the last 24 hours"
        "global" -> "The biggest songs worldwide right now"
        else -> "The biggest songs in your country right now"
    }
    val cardDp = shelfCardDp(
        androidx.compose.ui.platform.LocalConfiguration.current.screenWidthDp).dp
    Column(Modifier.padding(bottom = 24.dp).testTag("chart_row_${row.key}")) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 18.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(Modifier.weight(1f)) {
                Text(row.title, color = Color.White, fontSize = 22.sp, lineHeight = 26.sp,
                    fontWeight = FontWeight.Bold, letterSpacing = (-0.3).sp,
                    maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.testTag("chart_title_${row.key}"))
                Text(subtitle, color = ShelfGrey, fontSize = 13.5.sp, maxLines = 1,
                    overflow = TextOverflow.Ellipsis)
            }
            if (playable.isNotEmpty()) {
                CoverPlayButton(row.title, size = 36) {
                    actions.playQueue(playable.map { it.track }, 0)
                }
            }
        }
        Spacer(Modifier.height(12.dp))
        LazyRow(Modifier.fillMaxWidth(),
            contentPadding = PaddingValues(horizontal = 18.dp),
            horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            itemsIndexed(row.items) { _, item ->
                val t = item.track
                Column(
                    Modifier.width(cardDp)
                        .clickable { tap(item) }
                        .testTag("chart_${row.key}_${t.videoId ?: item.rank}"),
                ) {
                    // Clean art (bundle185): no rank pill or any
                    // text drawn on the cover. Rank is not shown;
                    // movement and plays stay below the art.
                    Box {
                        Cover(t.art(480), Modifier.size(cardDp),
                            radius = 6, desc = t.title, border = false)
                        if (resolving == "${row.key}:${item.rank}") {
                            Box(Modifier.size(cardDp)
                                .clip(RoundedCornerShape(6.dp))
                                .background(Color.Black.copy(alpha = 0.55f)),
                                Alignment.Center) {
                                WavyLoader()
                            }
                        }
                    }
                    CardTextStack(type = "Song", title = t.title,
                        sub = t.displayArtist)
                    val delta = item.delta
                    val movement = when {
                        delta == null -> if (row.key == "themis") "New" else null
                        delta > 0 -> "\u2191$delta"
                        delta < 0 -> "\u2193${-delta}"
                        else -> null
                    }
                    val meta = listOfNotNull(
                        movement,
                        if (item.plays24h > 0)
                            "${fmtCount(item.plays24h)} plays" else null,
                    ).joinToString(" \u00b7 ")
                    if (meta.isNotBlank()) {
                        Text(meta, color = Dim, fontSize = 12.sp,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}



// ---------------------------------------------------------------- DJ mode
/** DJ mode (Excel approved option C): dot-morph ring + light bars
 * on black, logo MARK top-left only, DJ pill top-right. Talks,
 * tells what's coming, just starts playing. Small DJ Switch pill
 * switches what's playing. Lines dynamic from the real queue. */
/** Approved DJ opening sound v3 option-5 sub heartbeat (Excel pick 2026-12-20): byte-identical embed of option-5.mp3. */
private const val DJ_OPENING_MP3_B64 =
    "SUQzBAAAAAAAI1RTU0UAAAAPAAADTGF2ZjYzLjE2LjEwMAAAAAAAAAAAAAAA//u0ZAAAAAAAAAAA" +
    "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAASW5mbwAAAA8AAAAlAABVgAANDRQUFBoaGiEhKCgoLy8v" +
    "NTU8PDxDQ0NKSkpQUFdXV15eXmVla2trcnJyeXmAgICGhoaNjY2UlJqamqGhoaior6+vtbW1vLzD" +
    "w8PKysrQ0NDX197e3uXl5evr8vLy+fn5//8AAAAATGF2YzYzLjI0AAAAAAAAAAAAAAAAJATgAAAA" +
    "AAAAVYA4iQu6AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
    "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
    "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
    "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
    "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
    "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
    "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//u0ZAAP" +
    "8AAAaQAAAAgAAA0gAAABAAABpBQAACAAADSCgAAETEFNRTMuMTAwVVVVVVVVVVVVVVVVVVVVVVVV" +
    "VVVMQU1FMy4xMDBVVVVVVVVVVVVVVVUXBQKBMNh0KAIAAAAAC/YMHHC1jFGhE4/51IdMYwDv88ww" +
    "GMMA9AKTCJAVEwDcBy/zAHwBUOADzAawFQwE0BSwbYA3YABMDg3h7gfGHzgbIhYkDZrjvIAMwBxo" +
    "AsMDEP5odL7uDYCH7Bc8FvwpH9C245oypNDnECLv/Q05dLqSRkij/0NN6BioGhKEvwfAk+DQlcKf" +
    "5wvDBc/V///3F9ImEgcDYbCZYQIAAF+wYKqEVGH0BpR/+qTGYx4Hc55gIK8MB7AWTCFgVcwDUBy/" +
    "zAMQCUHAE5gNYCoYCaApYGIQAwAAJgcG8PcD4w+cDZELEgbNciZMEUAFAH6hc780Ol90gtBFJCCw" +
    "fEOT+1txmRcpNDnDnEz/23l0umReLyy75SfKBIGhKEvwfKOPg0LnVL/nC58IF9X///OJYA9TLBkN" +
    "fgfJDQrCqQeBwTBlgRUwCIAHMCEAGzAXQC4ZAHBoAdMAIAB32z5q5ocYHqJCValPPCoxbw0CiKr1" +
    "MXiUi7aKNhfFmWmrmuF1GkMIVVKVZWbrk8c+iPthl/8VHoYZbVeH7BZgD1EsAQ1758qNEwLBDBIg" +
    "CcwXAErMA0AFTAegAcwF0AwBIA8JACJgAwAK8VusIgOWSPa61BFxYaBQBHUV4DK6wYelRRrb//kq" +
    "//u0RPUABPc5Rm5+YACaJgjMz8wADQAjCD3xgAGUg6EHvgAA2NirNVvJ4jCzjDy7WsrJFiz3arnU" +
    "puoWLRsy1ap5QAOyn+hDNnTSUzRofpMIyBxTm7cNZIc+8w3BkmPFQCWeXTFnNtJdp4UFAbEoOmER" +
    "YRtpVXRmOvpV387p3//rb//bFP9n+9OtwDHLjMcw5xpfNc3DvDCPASo7N8Nz1zHQkxIBAVKZWfg4" +
    "dQcJhtM1YRzHlDQJuw2ZiYTaJAYD9dnGyIhFLUBTsy4OtPoWmC4FiYVK3Ic7UCjaW5tfLZbjhOgt" +
    "pvkAYkifzpVMCpo5aUB0srYhqfWnTOlFqsBPqVC8oejFAyNDddhofzp65trHCjpWAfgpZGG9JJ06" +
    "UIuoFotxhn62v5oiEvX1VawMtVfEiNLRUyFG37SeHayon5ppxURDJWFA+VS+oEbphSsFsR5gsq5Z" +
    "Z2VXOS8zuCCcG5rwo2RPrt6nzSiIhWItgOhfmQtBGsxxGtlTzmj08dTASs4mdXbJgYDczH42OnxI" +
    "AZAHI2YZH3GmyllIh7+JiGEWCCdt4bhKZ8oBjpECUdSKabPLrf9rzAZBw+ITcBpCuH02Ke5xBv/+" +
    "/////////7jUUVQE1yoaeMeCC8DBIgPMzNLjDhzBBsS4LbAoLs3VysRvJ5rTfyQkA5tMjWJ1AyFV" +
    "zyNE8jJjiAuKiRciFJsSD5gnefJw4QlmHgKiTwlOLkKFAgYiSj+liEoIzBKPRgjE59uZK9CG0BMW" +
    "XVPDBKWj//u0ZP+B0kYGw5P80IEFDhdRf28YSCAbFU/7QANVON4B/iRoHQ+eIBStODislQ1BKPIW" +
    "k5srvlHJIQ8RkWMUiNk5GoPGzSg91KkgJmUFiAmFT0hWhyyQKY2oh0VLIJmxQu0jJEQgZacPBg4X" +
    "JZnCRCLW4NLkCERrdNDQofgaErdil80yejNWeS0AQgaqQQ6mi6GNMYEGjVChvwxwYYMMNmAIzBMQ" +
    "J0wNsE1MDTAFyEAHTjBIBKDgD+L3+i6kLrlVioXXQf0XBkUQaQqIbc5XT96v7b/97qar6r+wZ//7" +
    "PWQBmAS7CaC2SkmMtBqhhJgLoIgCcwA4AMMBuAFGXQAulpDoyqW09BKZsVmRMMonwLoysWiWXUPx" +
    "sYUQz2SMnECBZ5IGgy0ytUEBEnmq0gXewcNCVI0jYFUVHk5DKWlUdsUIdfKBAqd0hUSYwwlJYPVl" +
    "zgRoCdI409S0zWtiYlJFbtCQqm2zfUnhtpBw+un3SRUkw6IrXJV10eqEKiOaNsuPsmH7AhnPwrOs" +
    "hKfjphIzqiGSGGoXc4dEL9YLzlnsULdXGFIGC4ZRpjUIYUfoa0vGWNgmhp25LMYdQEqmDeAUtIYS" +
    "QAyVTBUwHCiBMINO0dyns212tf34XkkPrVS2uX9a69atBv0ehP/cmO47Rqf//Z//6RoACgKCEAIJ" +
    "ithRUYrQDHmittu5hOYLEa3i2DGAlhRJgdYAMNAABgZQAMHACZgS4Esqo4k3AEPLnbOTRyObD5U9" +
    "SHR6ORVUCtlKOuON//u0ZNuAArMHw818AADEDiehr6QAChAZEhnwAAQDwt7bPsAAKkNAYPaLz6I6" +
    "fdfdPHj0vlccXyoTKFZl3V75eXQxPJCozE9CXxyXnSkn+dptKR4uUkhcWVyGNZ5pwdFs7QYm8Uqr" +
    "nXyofMtgMPLp5CdXS3J5jQ3U1ZXqrstXCuqk1HjGjxcfltargblQc7ZJWEnM0dWsKnFUZZEo1Wrj" +
    "AgzEwqPiW6jQl1FTqI/hND1XMzMzMzMzMzMzMz9m3i4VlbtqdszMzMzMzMzMzMzKs65a6dMLjNPx" +
    "TgAAgAADZHitgwmQJrPkYHCDD1AnQ6N9kvMEpC2jBBwIqyYFGBrywwT4ChvuknuR64v/u9P//q/0" +
    "Uf/////1//u//+yoACEWEA4v4yrMCmA3zRXh3Qws0FkM9GGUzBhgnwwQMAiJgBkwE4AXbMYCgBPs" +
    "pgKo0K1AdZ5MYSZPEsCdkbJEiaSTZYxBQne+20RqrUE6pxzlVn08tYZKNyRE8mMciRMKRNTKULIy" +
    "EmDzdauH5qwLdEIUbM1l0fl2DZs/KbI8mXOjIeIiSB5eeolZkJqJAm3ii844FCRqyCJebnWz24B9" +
    "8yBlWcEljSyAy9VAec05GsbD91MsK3m5ayuxIiSbfTe//////////9SbAphyKFxFcv/////////+" +
    "ohiR01Jscx1H2QrRBh2oa+Zb2TOGKcBbZ8aiSIYw8IRmC4AoUQMGtAiJSYRWBdVLxIeLCYMySmEE" +
    "zBpit1skXDqw0WGDBYimTuN0//u0ZLOAAh4GRS58AADgsLfVz6QADjgbDBnwAAMAQt/XPmAAIdJM" +
    "Y4fUhxhiigTY1Js7SJAyG1k0ECx+mdueywukSEFEXptV/6DCILtf/8PjZggAIAAAAdWmb8mGggWR" +
    "lLaZQYBkD+mpqCcphuwI+YHsAYQAYCaA9IDQUEDPTFJXelkHyltSKRnEpwHO9H6Sg4mqYk+Szjjw" +
    "ya0ZSNp04Y885OC6eHy0KsjO49mGsVTmIO1K97TftpzYxGTf2AgstCjDsw1OzEST9mPWqNDTgoqS" +
    "Kam05orSznloES6BrbTTD1F8tSld09nV4fcQLN9YeajCVf/////////8DJHluZGGkoT/////////" +
    "/7qN/fSc4idVAUAAAgEEgO20aPTGawvo9jsv2MavDLjaRyV4xGYJVMFAA+39MJAAtYwYE6BJWSY5" +
    "AyxfvZuU209W+32Pe12PRvb+/8SX3+ixGit2yylX+z//7P/y1BzUAV0YMKB4mz+IG5iaIZIfdKTo" +
    "mNZgtRgJ4BApcYHkBhpjGDUAADeyCHnepp6URIHM2IzwDzISIrtpRVqzU1IK8hSYPwV7TM36o2ZJ" +
    "2rMrKVchS3R9dkjWXRnV1CQ6xTImSrp4uy0+Gn1po3CuSDm5pyQGdpqS66v11WKihJSxWLiBlciI" +
    "2m2W01DTXeywW0okvPFIm0EbpGvCyVzcEzjFzaSMYyVjJhXYyVUtJvjBBa+7//////////zjSEsi" +
    "jN8yN0f/////////+zZCXQpsnG0iixm3//u0ZJYAAqkGRMZ8AADVELfQz6QADLAjDhnwAAOLwt9X" +
    "PrAARWEYsUEmn5ZKIRk9AIyZNdiZmMRhbhgn4DtLDB+wFXEwZQCnnNcx++LuQ5ZneuWdupfSoWS5" +
    "BNOtJVCwjHtQTcuxlA42aGL1HSym1ioohNSqNqxyLKzlqEWtqR/9rVvQz/7siAEAAAAYGC4AGI+A" +
    "7JhrR/2YvsDCndXJhhiCAMaYHiAsR4wTEAkdcwM0AmZ7LKWxK178PINUFJ6I7mrEs9BWUDvUMh+Y" +
    "1BqJ8pHaWJFR9KUkWKKLKmhJLWn3rH1KLCliRgdk3QJhccg2QlxyTdFdROUTZdpuehJN5NcckkEz" +
    "VJmYHCcX284vLCw1VL2G0GxmhXTXG1Kqkwf6mbPmOcNSYcJhrT0S0sZL6Ipw4coxLTqKSbTypHJZ" +
    "CJUTFSY0yWZDYKFmpLkr//////82NzqWiakATTpsz//////9x1U41dNbN0EVPyfZhjKtQWI0Kkmi" +
    "MPKCYTb6C7QwvIKdMI6AVtmChgOlOYJaBFWCJB9r29VC0JpKElra9x5ebG1x7lPpprZmN6H53c27" +
    "Ta9K1NTPlh7bmViriVCxa4Yj/7VTLRf/1tlKjE2HpUw+ENyPkBQ3DFVQVs3aAKCMCDCWTA8AOkv4" +
    "YIYBdMvMDFAboZsX4BqWr8F5vuVY6mk1l81XVCL4hxtIkUdz8YzeshRKkbM5ruRuxRfn8fD9Vx+N" +
    "EiUUntFFIUrR2DPXkqjkU+sWz5pu6U/pV5ZKEmJO//u0ZGqAAwIGQ4Z8AADJkLfgz6QADCAhDhnw" +
    "AAMwQt+HPoAAikQ0a2oK2iUm5DbKl412T1qYotNdJPUa85wW6xrFlF5SWXt80rQYjIlLxrSFNBNU" +
    "5VHII//////////+QUtG24a/qJf/////////9DqQ6lNkkk0KaP/MIIjEhgnQ6rl4nMJ/DVDtLz+g" +
    "w6EHzMDXA4/MF4Av7BgjgGJK8N1dDmTCFi6F2PCFR3e+2SZe1v1wDV2vXRF70FVtW2fZYliBSnFg" +
    "u7nhVyZzvGLTj2f+RaKxAr/7NKhAADK/jQgwLUCeOpsBnzDhALY4hln3MYPDKDArQClkhgYoCvAJ" +
    "gyQEPjB9+H/msgjFRgWJMdnJEKeBQe7Y8+yxKOG5dhySKnYvSDTSBYqWKKtGHlq558B6LlwHgejw" +
    "6JQ41ELRxrZSXY8PEMHlh8PsGkDO0FtVynd7kxDBeApM3JRh44UZTWLsckCYx1HGqOMcQZGsLlPQ" +
    "uSULDKDuTTkDqHOMmzZNzxOSaQKGWjl8f//////ighB2WaVA4cNsZ//////+KQzPiVSXEBk+VaJE" +
    "NhDUmDHQxL0wnMEnMLGCRTA/gCsqAQBga4EYHAHRAADmAWAEqZk1rndaHE7uV7ukjp1aVksx5bh8" +
    "1jab6xFv8Llp7WRUfZI+TSeZFDNTn+HkvJlliFNFVmBvlck7zInpHoDbOhSdfUz+d882sSi2cms/" +
    "KpxSLOqSN0rTEgOkbmAc/KI9qM4/L5zDnhOMwhgOxMPaCiTA//u0RE0P9CZpwAd8YAKezafg74wA" +
    "TSAZBA/7YAmkA6CB/2wB1gBIwLcEgMEjAkDABgDUSAMjAMAD8SAMZRf7d1XnrSM3UggmfRLgl0CC" +
    "HhVhQMUg4NhDoZqXagwp6Ke/+ih2Ch91dBc13WUxgjYmEILhCrGeM1W4NkJQUMwzqgzKHIkVGigh" +
    "bGxijTDh8zhq6F0T2UGq3YBKQJI9JGIgnsqGo6vkIocNoYdi2dpDhweNw0Z9IyOSloQxcAHjlxUM" +
    "3ChrBRwBh8tWsJBro5+2rLjORbr3WpopdIasFQZWJ3G2CKkryIjy2ryUoNcX5lX7XNvv/f30/h3/" +
    "PFiOp+2dbWXzp/Yo9y2Es6E3tsrqHW367H7Z9r5zVo/m45SdAyO49KoyKgIBOzDQAHU4CaDGQss+" +
    "mg9OFz38ClgO2r827z0n3W0pSPfG789l8Xf9UwCkvRw+p2sBN+t+o2i/aOX8mYdFvNvbQZRkKvLV" +
    "u21baeNg6249avfFfU382gLZvdJFM0t/0zEHE6Aw2YXVMEJBXzAuwK4wQACQMBUAUjAHgB8wCcAD" +
    "CoAegOXpID48BrBh6AqsVmRrO7IseLdmVc2AjE6FbQsNVZtZa4exbVvcjywoPWyjoUtKi4YfTpf6" +
    "bOs2M1gIcA8vRd4OGDZWzLiRRkwhkKtMCxBLjA6gL4wIwCMAACeEAEaqY8ARAoAMvP9Dsqll+ECg" +
    "6lBESo01olHCrOkMHzCRAS8TCrsBYzaAeQGuTEI2wRCMjLDJE3rCNBpK//u0ZGAAAw0GwgV8AADO" +
    "Dhelr6QATyAjChnwAAKnwuBXPlAAfY1ZtdVC2hZk40RooqnW8wypArJlBJERaiSPTYuSNc2wQvEJ" +
    "iBco9p9xZVKq4z2FIMnatZKPPSzwopDW1MNJQZkcgys2q2sX1CfxHU4HkCcjKS7WelEKAmxpTUOi" +
    "STSpMgUeQSjJETxonQstKas1McLqU1GHtBV5xZx/UYl8F2n+VCLBi7gP4YISBQSMwXcCgqGCNgat" +
    "3+46vDz8FyiIlSFSIuWeFEtTSQDqzriSz7lUOEphpJSCIqGDNQfFTSxcDm02lKTwuFSLlJJgohs6" +
    "BmnmVhJGxtqhUi40Lv/9IFawI3/+kBnnOLAACAAAGxuh6BhhoF8aCOMrmEIgN5nLpm8YCeClhwNR" +
    "LTAPgCi0YCmAmW86sgszm1FR4oOQQD7vMUpw+o8SRRB7C/V0AtGPWjDDIlVjyLUWQjIceo4lgYec" +
    "OmHmlHoxLOYiDlcRIeVCq61B8VIQc5HMhlFWKdEQrjbKScXXMY5GYaLuNkUioIud6xdWMMGneMOm" +
    "VLksYUb///zss57HEhcv///K7Rh1cQYcRT5z70Q30ZyvNWaLKTE0Ab0wn8KYMEvAWjAWwEMwOAC3" +
    "MBCAJTAFQCIwEEAqXfHat7mslKNn61Ig7lmqEWW5rSKbLs5kjyjR4IyK9VLWhxO6yQjlym8i63hq" +
    "YLJQZEsJkVVjMSQ/qlpmZWpt5HkSul4TTKWo2pZa1N0+Erf9hHwqxnH1k58ougBI//u0ZESJlFBs" +
    "QAd8YAKerdf275gASWwbCs/7QAIJuJ/V/gwgDACrKABgBL7uaFkR1GG6AnhgiQH6YHcBKmALADxg" +
    "EICYAgH4RAAbDi/rq3M8cZXmQMaDXw8VOHINqO7lwg31hsGkCJAEYrS7KRZKyfPmHSsoGxXIpK75" +
    "GZMPyDPsYnLIUyUtL1Xq5e9ysUbuugrO7vssXH9pfCmbob8z0lHaYjYSlsvv/Ua2ZPO5HPv+12yb" +
    "lkf6+5m/lSym/vrju3QlKRlDK5szU0achXNiQ5gwUAdzb3DTLzLljBAWdRVtoraFC63IfaojFzAm" +
    "BN0dOtYdseVyv+1e3o6PiqF7HC4skY3uf+rtSj9T7dTNSAkM+mayjFhBlM8hGTLoRBTYCDMNEAiE" +
    "yFC0HZgJAzuFejijfJM34LQYMShyyhy1jLFCpiaD2EUaBdaoZjGdsupdyEKP4QyzfeqR2TBNCB7M" +
    "XleS680OZv1KiMDiJFKbXyHLaGOV/ewlfoJCrk5FdzKQctpkDSr5KVfimGmwizMyZhbqNLouNDJj" +
    "wRI0klizE3FmPK0zb340JNMXJC9qvi/K/pbZzHs8v+MnvzH8yicp9Jq/kZ/eT/r/W5+nDeef2slD" +
    "0cFoa5fvM6Rfa2vOf38M6YcLSv+0fJVqdylrpMdr//7+f/Ct5InCUP6/iMAAa1M+3GNKA2ZiSwiu" +
    "YLiCYHsXZw7saUfmSjgYCrSQAsmApJtCufU/IdrFv7zVRU92FDjJHuMpKryKa105zNc+nvb3//u0" +
    "RFcP00sHwQP+2AJYhAhCf2UWDLAdBA/3QAmeA+BB/ugB1aG0+9zWGJOizvklJMoJxTb6ylpvSqRu" +
    "a+4XZml+CGfwqnpTHGNmvECSFJNebhQ7a3UXL+DGWtqmEBf2d1/q6zbeWB9/c9TXtO+UonUV2/83" +
    "/007n1jRLjGeEFB2+usX/z7dCCOknzGeyzYPz/3X0/yP779nknKbs0ctWb1G9WKqpnvyRmwNJ/7h" +
    "xGZsThkgaeTSWHQLKsbEDzSgKQftu8JX/pZuoPfUGTqryfLxXjHe9CXDk37Y5g+599nSeWoHnbi/" +
    "2dm9vkn1x6Z+6znO7er3Sr9Ukv62tJ76/XavWPvhAC0yimrVHo5j1JTqY96IBmDzgy5gXYCEYDkA" +
    "oGAmAIwGAJVEWys6WpY/Wv9KJ+ru7PtKRQaRGVYQIEIq0IMtYYcGT65sVa5z3VBBLo88ipTixXau" +
    "43SpAyc2OXJgB+tD6ULUrcr9aqnANSuY+TTQTm8yhsRfMIlCKzBPwCwwKIBOMBYAciYCBVe3VF5J" +
    "Cwtgs+IwO97CIZByljAGKlyExDe7Ru10aorY+ykAxzi0YnejW6zWLN9TaW82ve2pZdltu4OMPhHL" +
    "7jILQYQ1hFAoMNmCtTjSBXgw5wIJMHcAFpWYIWBPRAwTEBWkX7xx+4yRRAuuqTL0zw2WB+1ThT1b" +
    "XOXF/SrzWR3ynhhimHludd3Zelv0Np9vHl3QajLer7XGFNXbd2rLacQtdL+Qv+W65p33Xd8Qf6c2" +
    "IUZL//u0RJ2AAz4VQrV8QABbQNhBr4wAFXIXAhnzAALrwt/DPmAAHKN1sm+ir+jk9fVZePRuZTdr" +
    "ku61zEN3//////////u5zvmTn6///////////fj76yWxI/Z9/4MkrA/TR0woIxLAKLOU2R8jDYA0" +
    "Ewf4C+lpg0IDR5guYF1h3lrk1aiD5yHUkQMwoDEkrqub3s6KwlLYi7EOcgp7SeOU2kYR6KGZKGmp" +
    "lm7zcpeG5mFmJIvaRpaWXRpFyI9g7lEt01w58TuOSSA+cs+vBpRqZNCDnknslMTt601AyySszehW" +
    "4TW2pb2B5MtHlHz1lx7VCIiHv//////////sorJ7kV0lP//////////CsRQoYyZ6lWo2/u0vOHkC" +
    "DDHEQT8wawBlMDdA+jAmQGIwFcAaMAaAMTAJAB8wA0AKEgApybOeP45SqZl2Ka5G3Tupf8VekdNP" +
    "OlcszPM6RNDLp0/zKaEZ+TJ+SzHZ8z0r/dJ58pa3T+/KWpc71r85DHKHlZSvZlT6S059yOdk81v7" +
    "F4YXlzDIEU4BkywjnlyvcY1QoJgkgCGCOBcsGXdDABZidcKjJhWp5HPreKnwULCKI0oPBJ4AB8BC" +
    "6Uw3Y0WUFE0ybbidcR2qRt2FQohq4pa17n01GCimZtZVICa4VXeo4xzzCynQ43aAKZMLnBzjngRD" +
    "R8nTIwPjEUFzoINkEBGF3F3xivuFoV2uY772ySM5sJJHRP8U7J7lmnQbYP1Z+PUWyfSDcnlvfQt5" +
    "VBpbt53ukrxd//u0ZJaPhANowId8YABfIMgx7wwADOwdBA/3IEmIDWEl7KBQ7v7vWcK+nbM6f+l+" +
    "d++5O6/47u2gPW1z5BgFFwqAOhENhBpY0EA5DCPBgPSk2TjEDR+lsSCEPjYu+eou+5fhKr1yoaxj" +
    "c8M6jRPRohLkyAuZpvSOS1btqC51i0PBwusArRNAqaU9hu4aPoQrutRWDXepL7a4pd65EVRoITVc" +
    "a9g0NEtqOZagMng8OybNgCBTMDEC46gbkV8Kx3wQ1CzCGeyXsVwe9WVHKL+j1qi17M1/A/lyRDkE" +
    "R67EqPbPS0+uZmCV1rb14Q0hP1R9Ck3Z9n9o/l9gf9G/bJ933HG4taPY1bd8TSRY0PwJcs1KAawu" +
    "C+cmQBLLMFk1MHIfvCu2iGSp7G2RvxUh5p65F/5fkexF5yzSlllm5tGqQ/y8ihHeNH5Mtioin8Ob" +
    "T2Pzl8z+Q+ZuUzOfeEnna+lvsZkYInvmbuRHC9iObx7fz8zvrjjEJH8M4j/9zHuC6AyMoBVMDyA2" +
    "Tw4DWRzTrDEC1pO6053WOOXpTEqqaQY0dzEdVxBKNmpJmz6ZlXil70yTM4xVkl/8GiwHVphKaYIY" +
    "Z69juna1yPySKRgjUlWnGIjctRnsNaUhlRVIuBgTI52wFpTJEhRjmFijRo5Q5XakUaVaYvChy2Gt" +
    "LoMHcEjzQIR2ExPQDQMA+AVzvY6NMYkxYGjMaipjGI7SXS/8SODYqaDbBnz4R80P+LF+Hn5bTbcm" +
    "uef2EdI7C8yP1m5JHyn///u0ZNAP00IGwIP90AJuDcgQeyMWUFWy/g/oYsnAq+BF/AxZfzkK/O5k" +
    "dP0eZWcp05rAfMjsKfQRZA0Ud3lsc7d1EdeWoBfd0BlxhWUYAAOGsd9jAoRl8yW4LkMHACDDBegB" +
    "wwIcA1MAlAZTAVwAtgjYAuACqTn8NcrcDxhJUzqQpcuvRRZGE2DigMGMDEBju5SGS9JfIlLlz7AR" +
    "97KWdJiDvkd7dGXKg2Y4qFe7+MU7NS1PNsry28Pi04VPjSYnq1yOrsxnFzPmrmce07ylTmRmzE+b" +
    "g4QnQA22Ssj2fewOBY94zBiGDCeBnMGsEswawVzAFAMUxfpXqfd2mq/u8Y7qdb0ee9Xi/LKtjD20" +
    "y/tp5SeW2b7ZlFzjXvOrG0tZ8vhz+Zan7W6WcuH/r2hMQ18J7RLVuN8V63Lymy43fi3uEU+zu6+z" +
    "Lbue2mNiBZVzk3Hnd9U9lI+rLYWl/tRsNO5ub/GxlFrt64SC5EjKaVC0w1cLOOB1OhjENwjE+epz" +
    "eMXAGSzBoAB8wFcA9BQUgYAqAYGFIguEyYBOAMhgAuYBSAOGANgD1nwAoDbQBDACqlifBBcWWBih" +
    "yQXPGORMihBAtCFIiCqOTiZfdIMujqFzCyhyVut0VUE0jMc0c0miBEGMVtzyKZ445umRUipSIsTR" +
    "08vZSCazRBBNI3YnTheSWXTFJTpIulc0QL5mfNDA45mbGSzFE2SNjRE6m2gtKpzxgzLoIIO6dJ66" +
    "0noI3QZkakbOmtBpmtA0BIKv/8BG//u0ZPmABFhvQBV8YAKUzWfhrxgAW7mJBhn4gAFMAyIXPDAC" +
    "FAyWL/+gLPCgjtAGEAAAN2A9cwXAHzVrAZMQsFwxZyxDCCAxQu6DgUbwYANee4w40tLEZdMwRS3W" +
    "Vjm0J0KoV3q9Whj2nl7U/hjUVyT96rm0R9j/sR//7f/1LSUUxUxBTUUzLjEwMFVVVVVVVVVVVVVV" +
    "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVT1ZdWE/858tM01I" +
    "6DC0AE0wTUFcMDLAjDAqQGwwAwBJMA+APzAIQBwWAHkFZaAhgmQsTQxIoKYypm9yKmFKn8wiKYqq" +
    "tlgwHlNpU4K9W5tChzW5SeHT8pPLQ0W9z1CCh7BfaHOKgAAysyqmM4RsYXyNZixBTGDMByXJUYLv" +
    "PnQ2qWz7H2XipeAkGVTpskR4F/JJVYkn1q0VaMcpdO5tBGtrKtwtsQshd25uWa/v9J+tVhWeXbSv" +
    "m3hmd5gdgPyYbzFWLAikYGZmywCYLLU9J7anJMR4vF3iETnP1rTcVjLI1Ri4yxrWqcpcCFm1IBWl" +
    "aw0YULsQ/NK0jG4smqklaMMjEXkHLaGAkVkWEhCOMni0oAAZDGHDmlXhR5i6IayYDMARhADcGALo" +
    "cABpYv2270UxJIMV3k7lu7eE8/MpDXhA5da+JPmDPshal4dyRNRoZVvJt6Rlu5FK3N/amYJG8O8C" +
    "VwPUetIR0yGzaTyAg2zsdBKECzNjlIiy1Z6T//u0ZL4PgykGwgd8AABJANhp7wwADDAdBg/vAkIj" +
    "M1/J8w15GSsVpORGQwo4YJao3lnlCzbpqdDkccJQ6rom1SpMQU1FMy4xMDCqqqqqqqqqqqqqqqqq" +
    "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
    "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqgQPIABmXfdY" +
    "bX2lfGfriexgOAMIbHjmTPRiaiYgYHHYCmGcTjnGVU+iacQCxpjWTN7ra///7tn7//7d/+Md/+zv" +
    "EA2TEvTEtHANJUPgwZwSDGjMdQDIsqiMuiuQzuwRy4hPEIiKvuC0hzuRrT1rsSbUqFoU03Sbffci" +
    "V56/99D+XzLQyM6XPQ+cl2/L4XpqS0nN6unrGj53uvDvM9jbwv91/jvNM+bxPyvI34KgXalZSG6l" +
    "+w51hCXEaRuEgmDrAbZzsEasjnnUaRqdTWVNnFv10a/GmjQiKICKSr2Xvdo/oNr/pfRTRr39D1e0" +
    "22M7dlejTjOxXdQMiAGc/9QZfqG55/hWGJoDOYBICjrtdZK/9PUvXLmJ7amWTh9dBFCOOIEcNtl6" +
    "MxYlECaeplRtlEFhgjT9V3HBYmZLoWRBsQxRTuLB/qjwO7K03FYgJFzmLso6C7M8olJ+neGTZFtg" +
    "+i4QHfd09CLedZDDKczrrQzc762uzSZvSMIkkzZzPbFy//u0ZL+FwggGw7P7wJBurVgReyMWCPAb" +
    "DE/vIgKSuJ8J5Jm4epiBnAmtJD0Ssifs6GxZ8Q9pVWpJS5WpXRLGYrJMQU1FMy4xMDCqqqqqqqqq" +
    "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
    "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqo/NJpQMlUBejrniDw1gzW4sDN0UTJA" +
    "ODF8Lz8sNZoxR1ST7Clc+PQKBIgbbk3KMDIsaa1zFiQs9a2rAh0q4XaOqMKkVoh+K1NcLOQlCUCr" +
    "McTekiPoRHPO6HyYhFHG31PbQtQbSkwAiQaWnI2mkjaSHTAvADg8iQcCqhqsAHyYW20dfXuvwi5X" +
    "BtpDUnImMqriylqGMFe2ZleEMQsFq4+3a3F5sT6MDic5ymb1WsBF8M31OFb290T8nPof7plPkN66" +
    "C3zp5H//v////8BffKgG001mhuSKH4cj6aRkLAjn0jRwQSJTwssAIjLdo6PSFCD1rmFJAB6wCgrc" +
    "DqhA9rz6D6930ZPV7f/9Hs++zPf///S87m+pD50oiOxEx4wqAozNcDXEAzBXAXREooBEDyYWA1Sn" +
    "J9yYwfnl2YpW4NTuXNQP0kZXVtE3ONae/5+ZdQpmt4mEVpd2SoCiow2YTxIne1qWK7bEofcKSy/h" +
    "2s6K8xOcUi6UlXRZ5yDEdgSqszLlkjT9PJilbJRajVKTNgwuSSw6//u0ZMmAAzEGwYP9yCBlYwht" +
    "dYMiSMgZDs/7YAJ1uJ8B7JhY1JoWciQ4ShZNnIxOEIRqcnTy0awg7QxcUXl4XtVMQU1FMy4xMDBV" +
    "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVlAAMZF98TA4mLgyHAW3MA5A0zAZwI4wLA" +
    "BSMAeAJjAAABkDAG4hABUznksDV+yt5RwKFW77EKqaO7v7er+/9dsizzqvxT6K/7av/3EBZQATvc" +
    "ofMwMno0lTuzHFFBMH8IYwnAbDBCAwEQBqJa22+aZSa/Pm2jpfJwyzdN3uY0x8gFtDrm61dLbWy0" +
    "3ePDsrH31k///21X3uHbk93s+Y32djWqIb9v3e6x3aWrM8tiOV3x/n3zjV9tml/9jJVleI+6Zyt2" +
    "DM74UV2rouSWdWJY+Z5o3dp3b9s2ecLIMOkB9zP7DX4wjIKZP5aQEjHGAagwQMBi0YHKBSZGCygY" +
    "9hYEyy0TBvl9YKZ9y7X4l5pkMrSKZG75RhcWT6lNQqjzAwUG0WvS6TSmj0oFf/xyxdQv/9Aqpa0A" +
    "ACAAAHCiihRheoCEYngNwGB1AiJjZxBoYYoAjmBFACVYwEkA42BgSOdtVr96joqKqYSKzpt2QrSc" +
    "6Rte3u8TOPTqfvZMqbTSNWmxA0lZuQckaZiCfzWFkEZwzg5+R6TeyjZSxND5Da1wuDi698rRnY9F" +
    "aVIIsu8KpEjaBCQMQk1YqUbQLJiKT01t+a2TSN2V1f6gdedvZxc0gVCnJf////u0ZOqAAmEGwxV8" +
    "AACL6+gGrxgAS6wZDhnwAALyQl/XPmAB///////99UVB7GtSBH//////////hUohJssfpVA7H/YX" +
    "MLNEMj832zoyH8HLNVNF6DEFgocweoD/jJhEAH1YMF9Adt8zz/WRlJw/P9zYcpc6aHq68ejwOyZ7" +
    "ycnHycjc9IhQ8qRb98vyrJNzYieEkJYC7ct4WdPhmnuWXIlhMZDl+Rvg9zbuRSnlKOMDonCAcc4N" +
    "nhyv/QMbUcb/7BR5is6qYPuMaYA9TPGYD8xh8MAO6BfQjAeQQMwSMATf4wagCPlxgJQClEKOk+zN" +
    "z4C0TNh4Qi5YKgpGdrJiQgNHBNhGLRNLrzI0ErMJLyyZZg6sZeN3Nh6KfMtH2RYUlk1CNg8cRHtp" +
    "UyRHKcueQprNUdKIUCgqpATIVJII4vA+SMkgoTUM5RY5haUR0yyTybTDxRyFs+FEULG3yXhhAFl1" +
    "lRdZAuw3KpKf9GKWFCRJTZtEJGTl4uVJdyzQrIA0wn//////////1pwbPwGkQVLoGf/////////+" +
    "PqnkSRfRoo3MWOK2PEDDJgz8/XBCDMMpDMj38yS0xN0OiMFfAsL5gHAHfgYNoBd73jn9k6aalqVm" +
    "hIsaidU5T0g8E4loYy7FRzxjtS82USA9AkUiyIWyT2pO0htynNPPULPPlEtyIqkkH2jXkzr//QB2" +
    "7Gf/o1mr/LSZhrAWea/slnGJJgAJxuA4uYUkEYGCXgUT9g4BIfcwKMC7hNLKJXJ7T7Nn//u0ZP+A" +
    "BBpZwgZ8YADgkLfAz6QADZwjDBnwAAN7wt8DPpAAqXEJKOYXOiRoUig/olOGYvOkASJzg1FWSwjo" +
    "SpiryOnCimEheCCYVKJEKrmzJcjQ3AkQIG3PJGKZFKS97BS0aaQ9jLBQr249GmGeuhXInD1wMqTE" +
    "boD+k9pLl8VKySmQHBhWUSTJvw0SrwmwyoTPVasyta6JYzIVtrNzJCBNEhnVaGyiaIlFlBAcXDzz" +
    "gq//////////4qL8Ws16krzf//////////aMlAsdlMMtTKlKO1fOUDDcgy8xSMu0MXKCnz9FEwgy" +
    "LgMXMAkA/OmCygQU+YRiAkYZ/hj/WLH1qWMiP8yT1emVXPNSLhLpS385MqcuaMR6QyKaNkfCLIvh" +
    "OV/1/tlLayMc4b/E1ciysWqcsPfXhyyGcOZNmex3lkhcraEdbChD/yosGgsUQc/8ofcGT5cQADsA" +
    "A21051MP7A5DJPU1owJgCBMPAIRzEbAO0iCeKxgAYBFaAQNVPW8JBL61rFhhbF8jh7T24/KY/Kc1" +
    "95OO5RjGv1EZMp2dD6pFzlFpqUgnNFFOVzdLTJRE3ESe6ES2IH7NJ1mrLSdDJIHMUqE7uqmcxE5J" +
    "lYWzwZR90Extkq/i7ljIpzqKyTt5Xql9oQObI6bQrLJWifhm//////////85i0caNj2X////////" +
    "//9HQ20i2gE5xKghMddDPD9m1KQyVUL8NyfHpjEdAn8wWADD6YREAm6MDtAls+a5v/rz5DyJcvOT" +
    "//u0ZLWABBhjwgZ8YAC3EHgFz5gATsjHChnxgAPWwt7DPsAAtzTs5mv5H/vr2yw/nWPew532jfT+" +
    "hTHMJlAtNmDATHsUsRLc94Ge2QAC4wyDzX6wKYfa2aIpc0mEjP/6jVLD3/lDSlJFDuhDQww6wILN" +
    "sAbMTD8w7o/PsiGMUbASjAvQF5U5gggHzKTBVgD6GMoEivZ6hRkyo+KYVh+oJaCbXKqqHkPSlqPG" +
    "LCebk2ERDAdKqE75wjPlb6y6MnL2G6nS5DKaGXD1o3VIlXmp2+ZyPSgwQXIB9VcuaO4W15kkfPDu" +
    "7s+jXOE1UwcH9WlKQ+Qnkx0dH5kfuLn6XO1JeqiVWSVoOaxpxehMGtaqsO+LK08QC2bEjLvaVVCt" +
    "SeFho1YTmECVenPUp+08rQIFBIaQYmH10zMzMzMzMzMzMzMJwU1B1AhH62PD+ZmZmZmZmZmZmZl+" +
    "jIpcfTJy64jvNF6NCjERAkU+hQ5aMfsACDJ2Z9cxPEK6MEbAfLRgyoD7swW4CX3X1/d8Wc+6kboW" +
    "X919b/55EVPqnz2Xmlv9JW57HNW+75ZPIRcfh6/3NeFU8oRf5S9vEr2HTz+lNeSHfJrrf+ypl56O" +
    "h5DHkoJf/cKjbW/+osYYIgmAIgBQDilwYmGIYmD6ghJoGZxcYFgBxnTiDVxiXwJ+FgEbZgVIB5Aw" +
    "kEhR+Xym7fgDpkylNlGWjAnmfiiVHEzMkExOTEhOHYtRMkza41aBnorTcQLBSL7lsuuXkmmmog/Z" +
    "mi0TuOxI//u0ZHCAA9FgwoZ8YADcELfoz6QAD2TbBB3xgAG1j6CHvDAAW2h57aUg8xT5bJSlCVFS" +
    "QzqDYo0nE6wqX50jY6NTWypOuVFb0ZhdqkIhUESxGg5oqu5SVlZHW6KlsTlqpEKnh9hyhpGg6TcE" +
    "bHgnGRktI9JiBD51//////////7S5aLkU3oT4q//////////7bT+Waifm8mRmTiddhoJaG0aMKTm" +
    "GNJirRhk4HMYCsBRmB7AjosC6mAsgLxgGwBaSgDwKAMpP/Nd0ceec9eGdW/x8nhynXSz2ObkeR9T" +
    "p9e/qddTcqXPv5/rnTwpUDxqw0Ze4CuSwKFTRxrGcRtij44oI3Sp02MEJQvhAfbADGJWuaNjnQPO" +
    "NQU1jKKzAUEFMRoDkwfQhjA7AQDgNjASARLMpFJ1UuPcN5d+Z9NMjhHnK5eTKurLlYpXPKhhrQ6l" +
    "QwSJYIiYvDbC8Wi65TWSWKuedRqMk5GfWTkSxkDsCiXzKQE+hDVQIOFTGiwgOllJF0I5Nnm/OOmN" +
    "hD8DCtMWwPc72MNsUTPTAx4NL9LxTGcWmQLiMyw+J4Im3DEpW4wwPAViBKsbGttvPKUi4R0nVtOp" +
    "WUZE5EUBchCaZesB2qiiDWCw+qpq1tQlBR1rDptBB6KngQO1uc9wDN0DuU0LcMuPY1dKoJl0mWuf" +
    "fzqzWyfYikiyoFiMRkxRx8UVwbG4MMtNICCqZOw+ocGdOxrdKak5hToZds0KkTdeObzOV80Yk8pX" +
    "iFs+fSczeUxO2y9Q//u0ZF8I0zAGwQP+2AB5bEgBf6MITzGvBM/sYsnstyAF/gwp90ptWlZyK0nN" +
    "eigfEgDTFHsd90tYoJkHYC5Sa1J5DWHRwmlEE7VAQZMb8I5jE0A7Iwc0CnPyODkRE1wEM7CTHhAw" +
    "AIQTvo5v00RiWZkbmSzO1s1JEpoWTN7/vSjrLOHxGOkSGXnbYS+rmpSymhz8tiU/slVfnCUzSff9" +
    "P3pesSZX9yF7ar3sl5GvycW3MTOl5+WnpTPvYEV1y7JDDU1cAyyIdoPWJI12ojKBZMQjAwcGQCBm" +
    "ius6snncMmqEYV6ZmVsziGf0kM3FiEZs5XOmxFPZ+gnJUNjPciIOWh5GiMhmVYezMmoO0v/NUbLk" +
    "6Xw5rqdSWMjsu9TXe7Ge04ka8uTtebk2x1+GX0nbpZf0+wppMwiiAtg3PftaNSTMujV9EqMTIFU5" +
    "sUNUAxJeGiwIB1K26UNTD6+qHczkmW16/+ht1CZNo7xfE/rOt+VqXPMf+Shs7/9zvf7iL7uwgtIO" +
    "2klO7+teM+wQ3zLNq+e2/4hEa8g9xjjZOzc2Oi52lmOZvs89KmdzC/g0aBMZQjBiEGhw4AsYg5zp" +
    "NbiVcPwriffRCOKn5di780yfcz5I25Z8PLnS/b8vJZOr/b7h1Iyty7SaEzf/x6aL+RFTBl8hcTz6" +
    "Ul1xoa3L++X/w+/dJ9yKW9FkFP4QEZS3ohmb9/Y5nKJ7IZYsCaGBFAXZwbkachmYkRiQWms0lYzi" +
    "jx9d8jP08yvshcyKxlBORSaP//u0ZIMP00QIwQP+2AJsLLgQe2MITXRfBA/sYsmQC6CF7gwZ//8r" +
    "xoUI/nl9gv+zM3/uVvaTQvNtyLGM7Q3UDuh9e/tYX9OTgT3+xZ/x7pat60fzrDAj2Fvdpi0I6ghy" +
    "5CnHkSqyewAwWEZKBkO7IHTgCUOUymZGmRZP5arzzjw6CwEGd4T27biev/Z1GjVICznVzTdCuQIm" +
    "zXy/vPe+e6nnLoWlNaXP9zELAk7Yzj2273zWTF/EQJ9epfev8aRl5OIqTEFNRTMuMTAwqqqqqqqq" +
    "qqqqWURTiinQAzhYY+MnoBeTCbwU46cxzZ54NAEUySFiYYEAELOqbRmp6x2PVrpkR3V/hTdL7IDJ" +
    "luMcjxla6XYi/+x7lz8S1urL9gLMjCn/t75XO2p497JK5Gt/XqWjFU5DnDFA1tx4/cGurFwql22O" +
    "3U/L6zYE4EGANK+Iw16yzjWszDQhHcUMm+vhpcPwdf9ji5YJD3X7WsOB5w0iG4qdabTVs8VPKaMO" +
    "Zjdj2IvSzU80kUS6BjgxUavOa1enj1TuKoFtSrZACQlW400kj7jsOOSCB00PApzAcAZNJi0oCMj7" +
    "IpSBFd5dvmq9rksjMf3MiKzMRrQU6Rco8lc0hyIGNMUdQv88heK1JdJxQcblKhVh9IpTRN363Zz7" +
    "1mCDnRpoOAaid/MOZIggBhZDAaUJY+6komcrbWYoZg67VC7yqZfbaZFrJ3e/0s1T4eZQ/+1TzTJ7" +
    "3hEbXQ3QvMj+1fUi/yP+ZRU/b/6SZE/D//u0ZLWAk6sbwRP8GMJQYNhFe1gACqRzEU9gQoG0MCBB" +
    "/owhn8lO5FmR3X1PlxirUiLvhIHcisGchrRTO4DbbE8ArQCgaS9JqmqprK5jcYTkYGABMnfwGqdm" +
    "VPGADsyg5kz8j6KjS29nU+zNoUVL/kE29DqJXdtp8rIxP/i5hv9pvkb/Xy97szT/hlfCyp129Nmn" +
    "Rlu0y3a/8OL3lukz7f122Sp7vk75X3rLyn2dZKZb/nv3xX+/M2GyZjYpX8v2LS8wt/+/x/3QWXVH" +
    "/jsgDS2th03mUvnMZVBSTBBgIk61aNmOzOx4xgBRiUfVM/IUSTaFyevds9W4gftZdmZnhVoSVKDo" +
    "YBYipu13dl/tjM0H2yOzM0dWNSBdTuZWZbMlrxp93rTdPppd6g6/9rHfPj67zM+7ZJ2io1K2//Kl" +
    "OTblzK19ar1jnfzk81mspo9oNnKc3O0M+FZrZjd/eqpmNOoQAyq68MNjJCrTHaRM0wNYFWMfwQs6" +
    "DKSICowMRCAciAFPhrJlnZSjbRpijTImF4YyTxFN2uLi0mMy4/h6mSpu2Rrq5Yvpa7ioMqtEl+y+" +
    "y6peNZqFmbrpN3bc+4TuUxi0zINmXzM3UzctI96rbgynm4W2uktmhGh6mh0VU0k7ja5VGKvY6v8o" +
    "XOtAIqvdy0mQbKwxhK4fwds5mW1Bly2YyZGHE4FDlO3zWa8xHrSSsNIUsHGGTY9xJmriCbkpGpEh" +
    "9QMTB1ITuubNz/yblp3s1KucUyLnynpz3O/FNDn5//u0RP+IBGhpwDP6MLKTTdfhf2YWUUWc/i/t" +
    "AsndpqEl/YwgkhQylq6GNk3abBaIRUOCg1Jdzj62HQbkyIHGlNDxshwroF0AKAnJdzk5wVwtcZ6K" +
    "BCmCmATJ3qobcamgjAGRSIHWWsM/o5hyBU1DFB1DE5eRuMrMyLV+V5CamZIHkYXTWMFWs/sqGZuZ" +
    "bgitqmWxK2lMYMZFxUYsOHfwASb6B2JTBcYhBkbk86KyLVJKRG48QE4KMFjmRalNVGgkdY9EWB1h" +
    "AoScKAqF4MvKtJVC3sEmCACRKiqYcmYZnHLEGrGOYBAbhF+QvEoa2GHuvFb9EsJYX0My+mSB1ixY" +
    "SgYkEKDDhdDLJv8QZ1hMJRzYhTlncdWNg9y7wygTR++yuSngG7fFog+kD1G1Bu6w96KakC8ckUxx" +
    "a6XFbhhyMYQw9b2NQEzgmiSCw7rTOqWX1M9nhKbpIXgqtlvQgFgAQ4SpFnMgwH5jB3gswwRMCROG" +
    "OjTxk0AUMtETCgQtgqeHBzOhyFFgy4zmsTgaWg8SPDoIFWCwG6FDy6TTvsWRp7LzImVmJijE9rtS" +
    "daDzzqGRtRXTFlWPh02LtLrluWbVmC/OEFGVvfYr5Elhmbwo69MoVfNy8sI7SP5/L5EFpNgtUsAA" +
    "GM4EFhohQPKYxiEFiwCuYBYAAjwBcLACKUTLGsVZoqEIQDT72S99K1km+4mW5nrCLkwImiD5LjSB" +
    "dcPRziAykoiXZXGP+51B90TOQ3RXzy2Sm0x+pZHn1M5eJmpT//u0ZPyABG9wv6v7GLCGzZgJeyMW" +
    "UKGxAM/sYsokMt/J8w15B3EGaJIIU4UjU3Ldw/M6rE1LFJlhpIzuEpgiR3ZkQqE8skJtehPChBTS" +
    "MA0ru1cMzNI3jH6wuQwNoCTPLCNodMuICBLHnTAGD0RhjW8LNsYa8qltVW2tfTO0jJKk2i5sc4hY" +
    "4ZB5Q8a9TI2quW3nvsld+apYruN0kSdOkvT3McDoKmUh1XWKz2rbaHurTVrqGlBmbTTdOTMtrVPr" +
    "ao0WkT8c/CcUlcDtTRoewT5L5TdSjhhAGZ+26Bi/5PUcVZpiglGCBODQgFAGrMwuRyGLEH3Srksw" +
    "xOqV1XES0PUnVVN8NRJ0oHib7wfEwtpq+1XHSezIpvOVpuIdbU/nt+2dmz2+TnMQfdQvfj9vGNn3" +
    "X/epvC6d5UU2Pzj5lqjdd9a/V3On39yJruUgxRy73UnvXltjYtBUWzFPv12ztDsJMcQS6BVMf5dY" +
    "TOCyDAwrIBsMCYAeTrvDVHzLigcFaFEQBg9aYqfVomavvYbLJViwmKssQaWiEG2sbxDPNl4113a/" +
    "4ub9qjXiJ4i4l+pZWGS1LazLcvylPLa3zHrC3LXp3aukuMMiPWbjt6vrtp1ghzZuZglC/BJXb2tV" +
    "u6b/2hWcW9tIGhUQy49wxMVPDbzGjABAwBQBtOno2HzFKLuvtFQDBWmRTsZKbcpXpXFjHQSGyMf2" +
    "Uo0wiEtn+l2a66S7qEibtu7mh3Fa788Zfal3vqzC9tM6kQyVUuk/1XC0//u0RPkIhEdiP4v6QKKN" +
    "Tffhf4YIUB1TBM/pAon7qWBl/KBRqdRDR2tpUXtX2lRpdajfL1BCZ7JJni/SAZc1wr2vVP3R+v1J" +
    "CLMIim33JUxgZgpgYr0DHmDZglx71acSzGnHJk4kHDKHyDrBgn1k46KFXCRUFr10v6OiyPzHqMh+" +
    "NQLl26dfMZL4q7bx4QrC+Xq8z92mcbG31TbjO8JT3j01G1qsy8bb5+78ibfL7tHfZeEH/93Xb5zy" +
    "dzGdmR/Md0v43ZMo1l7c7KrmPu98dX938t4dNpdv7flyNAABhgDHmZ8N4ixY0HgQzCxAYPxE2xAh" +
    "FGpq01DMacqYUQImFw0d0UqUUyRggUj6KGN6oMECGFQrrl5bH9ZsuECM2J3puUKvWpEaWKHgJCWH" +
    "G3Js321h5zehZDKbRDIkzRg1Cm8dfEin1eq6Isc23spk48JM6lD8qIxExYcGDpZhInZnGKnC6qvB" +
    "vWR16YtIC3hwCiGmLsoVM1zhsmaccpFBkIZzcs09VvTKpZhs1XjJjPuPCacWgdnd52tyMbS6pkPp" +
    "bxsMWm/7TbJ9I5bO1wzbrxjmwm1vuXr9oy27R3rvmK2SsOuOTn7stsgcoxEFc2sy2N3P2pWZ28Q5" +
    "j/zwJa5Rq9IYjO9ofWuEptkvlJqkjRHhnOToCE1LCADCFBROyAxTQIAgnUAcSH7Eur4mygorswPU" +
    "BjHiCzSrAA3rUs7SNToMPk9Ss5QPIDNF9MlcMPEEQHRgT5iwOGtpA0pn0KlOCphM//u0ZPwAlJ5w" +
    "wDP7MLKE7Wf4eyMWUXW6/A/gwooct9+B7IxhhVg4ARxe8QKdyMOlQjiNh6ehHkgI2xaJbEI0bMhW" +
    "9GEhvzR3RlBUlEf7UrpnwqGYAMEsykAM7yi0TMnTnMxNMGoMC2Awzt8jYSTJpjBC1EmzMmb1N8qD" +
    "nj7rV/nJfIp5vmzjQdrs9a8O0RPfspopp3/O3k7ZrB9NW/tTNCO+/iXQ2XaHeN3z/l+p+7ezOY5j" +
    "W+NO/kG3cht3a1lXr58Letb75ru+M3iGvw/qfjtLf0z5eZmt7kq/cbMzKaoewk2qotjpbNvNu4ck" +
    "WEDEwLfdR138pA4JA+7IOElAwZiNgjqWQwVBFmREsWO6lCDzQ4wQhhMEY4KxZ9IWIa3FobgCkMba" +
    "/syGqj1IhmrQjZa9uyrgmWEVWkhI8MzwXypSQIVjUVSRksNW0mMH70xRfBKh3Q6eZNCUClUMwUHR" +
    "TcqimQSZSNUeGvikpRifYHWYFEBMGPxiJ0QoxggFwKm6/HvqVb1etVmeZCbHgksOhjsTA0iGSler" +
    "0bqaxgZJjs2KUKgUEDfIocR893QdA8V88cH5EiAImu0CY16yxV/UKbEM03d20X2F7VMQHiMM6ZEz" +
    "QiETZifvIYpFJUI0itoIcgVjvylNqLRARgDLm3WArkGy2WQaWJjZnPDZGB4CgY5gwyGawjW3/Cjm" +
    "OcSXRPItHMawa1LduIN04ucNY1d+YtXpdh9PcXBNc/1Y+FZFGVTQ5dWUk1G8scta9V+RN3EM//u0" +
    "ZPQN1FJuP4v6MLKB7WfgewMUUX3A/A/oY4ITuB/F7CBRu9nu7YwrQe9mZkXxLX0lI3zELb+mVXT/" +
    "7kju7uHT5net0J5yKm1p1hHsZaqswX8RYq6ZlhMFCUrpRUzjNDnMjUG2jnjs0YHM5CAUehw0ha48" +
    "TmqVjth6OvcmoYSLuqiAYtXITLKNCUOx9MigQwkVRtun4iWV8v0N/M6TJ8L7kZnxHh7XnnmTNuMR" +
    "RfJL2Jm+Tp0puVhHSZzOx4XUQoQitSmWVxB7VrWeZOb9Uqb8O9Mizck3kF/zLSN1AwVQLKLGVC0J" +
    "xKSbq3M93KStPY1jQXgwaNCKxiB9JDqsKBOSO7mKUyrLUXdnJKQsVHLVYUfhwBZTcICCGrFkDOFu" +
    "6OSNcn+wdPCoJIJsIOH1GpmjBs8zelkLcQQgwdMoqtUxowU/Qy4KCBkO7g6xigwNycWDugYaADJp" +
    "wIsphECA4Bs1BqqZlgB1mJkA1hgo4BKNmpFdBzgNF5iwEBABu9AfsFRJmMXvjpKU82ut0qkiksvn" +
    "30EM82NMIQksvEyNRzZYjkPmdvm7LIam7W3MvHtA7zjpVSCLwynh55fRdm1+XdHak6Sn3NeysiJp" +
    "9xunevTzuS0shl/axqymfXZ2Q3NvZmW8TWybF7r7ZUB9FFf1jZzXirAMa6GMwjCljBFAoMAoAEt8" +
    "rC4xCpCiRx1YjVP2CctIpGFI5n5koVCB0GtYXYTtTYirRGUwXUSwmDGY9OQiVBDD1t8A6zASBsHV" +
    "GY7k//u0ZPOA89RfwUv7GEKKDifgewMcEmme/K/swsoWt5+B4wzpOcrmDJm+mMgKNvnazR3kDVBL" +
    "1yXz6CGIMIZUQIb5piQsGCqOzR8l4K+GnjiwNmHpSf56Y7AjaoAMtFadjAmB/UxLoElMAjALDU0s" +
    "0kS1qhmsoeBGJBwSIz4I28gQgUSMAFIpobxKQuJg4ei9lcKoJaaGgkjabq+RPT0VPMiIyqUzIoUd" +
    "KlxrFYiwVFB0dTyIWzyXIIDDWcYr5MNkzvra55giNtYwOBImZiyJ1TjLjVg9u+4ZzYnzBV0cZKAZ" +
    "tFRNXMa40Sw5zK7FpEhFRYFIaAdHgAlOHXhuYrnanF/fdM/aO0m/Z21QrEI7pBYwMTyzDHoJiWkV" +
    "fjki9bNd4jw4mRKc3JCc8w+ddiTKr7nsIaFHBpqT5C9yBOXtF6kci733KashrHK6Jnm6N0ZoIHyn" +
    "HXFKHq0Jnblx7sgLaVADRX7bNt9oMzcQKTCOA1ME0B4wKACwEBMJACsXeOGqLe8oXemdr1/42xnq" +
    "jXRckFdB31mk84iMFI+pUfgVMO5MAA0wbej7IymdIQfTIUXwd9+vkZOlI7L2Q2sP+t4rSsDBMxZV" +
    "WOWGtoYpR7ItMj3Qz73ybwW1SzRVOZlIbkxDNqfChYmICOgaMldppeKVGYakBi8JBVRl1X2NIJ2p" +
    "PJLKxlpx682169lXmnkOWU4wt2TkhwjOZPawg8qzju9LufH1nMK2ZmKPU5UN7cqvERFGPjvbNkKi" +
    "tjMbfeSVtOu4//u0ZPKMhCNsv4v4GLJ/q4gWeMNeUOmfAE8YbcopNt+V7hgRd8xls76+9s+yd14z" +
    "bGGKKqOXSi9qoZrZJ9qln694Zj07b6rYnI135E16y5vG5VhAqgUAKckTTTPkm+P0ygMpQWAgFFUA" +
    "VVm4xKvnzv94z9m739l6++n8HqIku8OZ0phRtJRZC1SnlUIw6RlIfPaH6fXOrOEz5z1hJnqa155l" +
    "yThWaGeiFrM8/PyfzettPSWGQ0LDwCDyyJggwk0GVVU1eTSgBk3TFGvgPqY04YosC+PAYkQByWCn" +
    "3UfQepD25FovQ+M8pGRXRnu4c+UoZ7FhqrEDIE1OaDBbbR4Rgjc9TW6MOwtEyeMKRzOXMAB7B6pU" +
    "QaeJ/wRkTKhqbs+rk1YxBs448Vol0fCHAVOnmJgimhgy9wwc5BQMsyJktUDMCu4XMx9jCbVmzRHy" +
    "CMSIA2f3AjlQbqPoV9MFAYJAJScWW6EXrgiAbnHImqeVFEWiDZJWkfCoPOSQQxRocMVQKoW93eE1" +
    "1Si7iMzLTSTMUck5j4fSOqznOhSkqzbRxi5lD1jtSNTHMOZS/hOoL12Ki2umeE73ltFnm4keXi82" +
    "WlKJctvzlMUjS6ptt8q5yWN1GsNLUW8M1FqY/NpGs69Tp7NfVLc2TyGTdvHPOOzIy0QTE4aMFAku" +
    "UmC1Olf7cgll+2ZCaMJElDSlWkmbtRSj0kiz5wxBRjm/I1xadF3ZKFQUlbcS8XrYBnLOymb8ySNO" +
    "lKK9vbfLaWOW3mztzvJz//u0ZPWA04FTwtOmG3CKLgfheMNOUrnA+i90wMJWN59B7hgpU73POVup" +
    "yeYfRpnWnby6GQ/9Hbm4X3pkobDTfZrUbdPMTUvW54FIfCDNebNQvvckCDmGlaSryZ0EpwozyJ/T" +
    "GaMsMJQPQwJwHwIAEiezB34hDhOIcqHrlF2cY3YyQPzKlHiOF4AxBenEb2gpnIFNZIYeR4zKkABl" +
    "RqQctxTwIZfVYqg9komgnaAiHWSCWd0xiMbEKKbMrw8PDrjxjJfBGWEIpLi84rld2DSmykDaERsr" +
    "LaYbDaYNUItHBIYUUSweDkjOhcPOKYM8yoiBjAPBPHIiqaKALBs4dSnvT8rxwSBAwgAIogiiOFRm" +
    "Z5gsKLVRKg7MpTdzOxBrocesqBYthVCJWcT7kgInSOylx2oO9YDzKIWa3DlYqlldEM8ht3CKAIzP" +
    "jV55oQtwR1aVaRzZsc71IJsloQiByZNwSRjyNSquWOg0pIHQSZwVkBh+AkGREDCYIYCADaEOSRba" +
    "MRyZ6QrFxzIK4lCujCq6sQ/nuhGFzemRhTYyIRAsUGWeuRByMRk1DFNcH1nolqV1zABTAlXGQhTg" +
    "jw4zk2d45DEJUHFVBmSODcRqoZwqxDsqsYTacb7N/R6rhNBdCpcjHLx1pCHQ0GoIoSDWbmF7gDjD" +
    "WgTQN7kg0yAA9QYAyKAAMZaxL4pKh4MkhSIAu5oqzJPxImi5qOqGEgNqiPejiTHo6LD1HIUTN12Q" +
    "nmeQ7qaqD5kHDm73lDUW7qUZyOD8//u0RPCP9DZwPwPGGmKF7hfgeyMYUL3A/A9gYsoet1+B4w0x" +
    "YH4QhU0JyUzpmZMVcs6PICw9GwRpC3igjvhlDIM2BgWJrZnB1RCLr3FG7TJxBiLkYWuNCoI6CIEG" +
    "1WAOJNLcyJTyTbqo1onMlCgMMhgUlbIo7axh6xLVHLoiESFORRmZJvgpI1WGBKbjzxJZiZ5xRQFn" +
    "xoLIom/QZVKvlMnuvc2TbCaLynhGSLpsdaRFeHkAsERrmScQrDrth03XvWuNS5GomDYLTzk2QuB6" +
    "aD3B1wJgEjZqlXmsysPO6wptcml5QetPb3dXn5tnc+0LKwqzvCCfPcvXuUXx4A17VajezAGMlQG4" +
    "wAAIjAFAJLQJjsQcunJUiVAzHFELbBHa7k7vUJ5WLpED7Ns2JJ2MEi9cOIdItjEZxT0Kguz+QUfm" +
    "Gw9sXppmK1kPcnHabJjOpA5OjM90iURM2Kh0aQAkOcjb/nVpDvMY2Q0IerRWdc1TREH7jLy51MvD" +
    "X6FW1KT7oKp8PL7n1s5eTdwRzIupM8z7oy2c0wOACDAaQzPpnLh9mGYE+CgElAWtRWXW7P22b26r" +
    "iX8U1G6ndPuoYgRnSOsiR56gQiMcnhAzEZmSvmRFsZHXFbIJdEhHuyB+HMwZ8RlBZ0qrvm4R4CNr" +
    "Xs8jIMVfrAzLHCxmsVIb54OKq9rR4GYinWlJzM17HDG9PKEZPNRXAYCzZtHm95kVMVZrczNA2zDK" +
    "CHCoCiCVW59X+5nJkzNYjrGZiTKQaq66yMQN//u0RPEJhPBvvgvbMFKcTefReSZOUBWo/s8Ya8ny" +
    "s6BZ4w05NDXZxBEDmLqEVPUsVufUd4GIBcOJAQbHHtW8ivKeWbkfrM3e+uRzP4DrFvakmR00Jc/y" +
    "iiczYyuCIZSptVDRHvPkMsBuX01L3+l6zYwk6JVAHK/BsIUysPTjo2OfMUQYowsgpjBUAhMD0CUw" +
    "FQGxYA5oDdqeNwPSVZuYkpZGo0uXkbIUYmcv0Wvjp9bUDVQ3rEk5KLTXPLURlJI3TTthaBmlFfMy" +
    "k1FGwo3npizS5ZpeUELK7FOgw2RuoUOZtrrYlafaZjBeWbBpdHNKkl2o0Sl4yZGWkk4s5bGTQIzX" +
    "TgX2Kh5aCss1VuUMlOrY2WTk0sbn1+pjSCM3RpjBk1CSFbsM0r3rQQ1PVk1nANMkYwz6T8DDeEUM" +
    "IAF4wAgCQgBcs2zqWVHtleo5P0v8PCmJxNuCdsoctDpWCSAWXis9yBEYMkpJEzAnJHOSeVirLJRN" +
    "VaTDK0nS3dhhhtbkiBbS2ptqV5Tks2kRPivFvEm71mXlKacXTVikSSpqnPXKr25SMZ5BY42jlJNK" +
    "MivpqaaU0VkzqZJ4r2sluVCqZWOtKw18oNsT6BNVVmDLCs+gljCSs0qniqN82p62rCUEAkgAA8Wr" +
    "8xtDo9LZww/BQyNDQymIMDAD6PIkAZhWKBiCKFJuEsTAgTioJIuJOeA24AdNSEcY0zUEMANdgHTa" +
    "gQcd5qCEwGVgDl0VJSLj2xFyJg3sBhMBAoYSAFF0FTUn//u0ZOMABaRwvYV5IAKwjhfBryQAYDoX" +
    "CLnZgAMowuFXOxAAyTRL5PhgUTcFvwciKSDASKL7usnyuXTc+Yh6Is4MjCAoywZGEc000rVl8+s3" +
    "Pzc2FzB8QhKM0ILCEpBhBZmQteylnz83N0U02FakGEpCtRxCghcpEhQQuVBOtFBnUtaSzdNFN1ma" +
    "lm6bJkSFlDMj0LKFyj0LKGZHoXEMyPTutFSCKTJ////Ws+mybrdJ3///4zQ4R7FxDhHscQ4R7HEO" +
    "0ewAQAAADswEwcUJnSpphCAxmygRhyF6hdhlrNwACgFAr9SynLACpKKRJNAA2BAUnm5XPCWBjYRi" +
    "7KNyuwvhAYUKpfNzZFNxrCEwzo6hW2+7H0mTjpIcK2HJIcMs9LdJBI+tNNEckmhziGk0OcQ1FfoM" +
    "m6FNBaZeHOJkvDnEVLxFmXZ77IvptWbyKl4ixMmxFiKmxFid3dfVW9CySkVupas2IsTpsRYumxPE" +
    "6fJ4nT6tBakr6H///snvrpof//8nidPk8XTcvGp82KpuCDdqKF9TQ84NBSXEUCYMzEADRSo9SqNS" +
    "6u+rWScuaXLnoSSDUnLmjIyPoRBBqIx8uMhKPkMQQamT1ly56EkgiTnrLjJdCIINTL5s1bTkxXfN" +
    "rW05MXpm1ratMXpnLW1lbaZy1tZW2mZtbVpi9vZa2rTF7a5a2rTm21m1tWrbbWbW1atttZtbVq22" +
    "1m36ytttZt+srbbWc/WVttrOfrK39rOfrK39rOfrK39rOfNVo3en//u0RFiP9XpwvzdhgAKx7jdQ" +
    "7DAAAAABpAAAACAAADSAAAAE2UySKYMz0CFMyUfnxYjIX2cqVq2oSQDP8mEonNhKACIz1joyPoRB" +
    "BEnPYuMl0JJBqZfjS56EkiSffLS57TESV3zZc9piJK75sue05JK6es1bTkxXb2NW05MXt7LW05MX" +
    "t7LW05MXtrlracmL21y1tOTF7a5a2nJi9tZtbVpi9tZtbTkxe2s2tpyYvbWbW1aYvbWbW1aYvbWb" +
    "W1aYvVr1racmL1XetbTkxerXrW1acvfVTEFNRTMuMTAwVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
    "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
    "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
    "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
    "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
    "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
    "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV"

private fun playDjOpeningSound(ctx: Context) {
    runCatching {
        val f = File(ctx.cacheDir, "dj_opening.mp3")
        if (!f.exists() || f.length() == 0L) {
            f.writeBytes(Base64.decode(DJ_OPENING_MP3_B64, Base64.DEFAULT))
        }
        android.media.MediaPlayer().apply {
            setDataSource(f.absolutePath)
            setOnCompletionListener { it.release() }
            setOnErrorListener { mp, _, _ -> mp.release(); true }
            prepare(); start()
        }
    }
}

/** DJ pill session gate (Excel 2026-12-22): the fullscreen
 *  player's DJ pill must NOT show always. It appears only after
 *  the user taps DJ, the DJ talks, and the user closes DJ -- then
 *  it stays in the player for that session. In-memory only:
 *  an app restart hides it again until DJ is used again. */
object DjSession {
    var pillUnlocked by mutableStateOf(false)
    // Pill tap after a DJ session = DJ Switch in-player (switch
    // DJ song + Brian talks again), NOT reopening the DJ screen
    // (Excel clarification 2026-12-22). Switch state lives here
    // so the guard survives player close/reopen in the session.
    var switching by mutableStateOf(false)
    var switchCount = 0
    val lineSeed = kotlin.random.Random.nextInt(1000)

    /** Excel 2026-12-23: tapping another track outside DJ ends
     *  the session. Pill + miniplayer wave hide (pillUnlocked),
     *  set-boundary commentary disarms (DjPools, incl. talk/set
     *  state reset), any talking line stops, Switch state
     *  resets. The pre-DJ snapshot lives in DjScreen and is
     *  dropped with it; explicit play replaces the queue, so
     *  nothing restores over the user's pick. Next DJ entry
     *  starts fresh at set 1. */
    fun endSession() {
        val wasActive = pillUnlocked || DjPools.armed || switching
        pillUnlocked = false
        switching = false
        switchCount = 0
        DjPools.disarm()
        if (wasActive) {
            DJVoice.stopAll()
            Api.logProof("dj session ended by explicit play")
        }
    }
}

/** DJ Switch from outside the DJ screen (0.5.14): fullscreen
 *  player pill + miniplayer wave button. Copied from DjScreen's
 *  DJ Switch pill: pause under the line, Brian pivot line talks
 *  again, next DJ song, play. Caller stays where they are --
 *  player stays open, miniplayer stays on its screen, DJ screen
 *  never opens. */
@Composable
fun rememberDjSwitch(
    hasTrack: Boolean,
    playing: Boolean,
    nextArtist: String?,
    toggle: () -> Unit,
    next: () -> Unit,
    queue: List<Track> = emptyList(),
    queueIndex: Int = -1,
    seekToIndex: (Int) -> Unit = {},
): () -> Unit {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val djVoice = remember { DJVoice(ctx.applicationContext) }
    DisposableEffect(Unit) { onDispose { djVoice.stop() } }
    // Latest values at tap time, not first composition.
    val hasNow: Boolean by rememberUpdatedState(hasTrack)
    val playingNow: Boolean by rememberUpdatedState(playing)
    val artistNow: String? by rememberUpdatedState(nextArtist)
    val toggleNow: () -> Unit by rememberUpdatedState(toggle)
    val nextNow: () -> Unit by rememberUpdatedState(next)
    val queueNow: List<Track> by rememberUpdatedState(queue)
    val indexNow: Int by rememberUpdatedState(queueIndex)
    val seekNow: (Int) -> Unit by rememberUpdatedState(seekToIndex)
    return {
        if (!DjSession.switching && !DjPools.announcing && hasNow) {
            DjSession.switching = true
            DjSession.switchCount++
            if (playingNow) toggleNow()
            val gen = DjPools.sessionGeneration
            scope.launch {
                try {
                    // Switch = jump to the next mini-set when a
                    // DJ set plan is armed (Android parity with
                    // the iPhone mood queue); plain-next + pivot
                    // only when no set plan exists.
                    val target = DjPools.nextSet(queueNow, indexNow)
                    if (target != null) {
                        val (idx, set) = target
                        DjPools.markAnnounced(set)
                        set.diagnostic?.let { Api.logProof("dj $it") }
                        try {
                            if (set.speak &&
                                DjPools.shouldTalk(set.number)) {
                                set.commentary?.let { djVoice.speak(it) }
                                if (gen == DjPools.sessionGeneration) {
                                    DjSession.pillUnlocked = true
                                }
                            }
                        } finally {
                            // Seek even if the screen closed (scope
                            // cancelled) during commentary -- but
                            // not after an explicit play ended the
                            // session: the user's pick wins.
                            if (gen == DjPools.sessionGeneration) {
                                seekNow(idx)
                            }
                        }
                    } else {
                        try {
                            if (DjPools.talkMode() != DjTalkMode.OFF) {
                                djVoice.speak(DJLines.pivot(
                                    artistNow,
                                    DjSession.lineSeed +
                                        DjSession.switchCount))
                            }
                        } finally {
                            if (gen == DjPools.sessionGeneration) {
                                nextNow()
                                toggleNow()
                            }
                        }
                    }
                } finally {
                    DjSession.switching = false
                }
            }
        }
    }
}

@Composable
fun DjScreen(actions: Actions, onClose: () -> Unit) {
    var phase by remember { mutableIntStateOf(0) }
    var switchCount by remember { mutableIntStateOf(0) }
    var loading by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    var switching by remember { mutableStateOf(false) }
    var talked by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val djCtx = LocalContext.current
    val djVoice = remember { DJVoice(djCtx.applicationContext) }
    val lineSeed = remember { kotlin.random.Random.nextInt(1000) }
    // Pre-DJ queue snapshot (first composition = DJ entry).
    // A DJ replace (cold start, or mid-song set installed behind
    // the playing song) arms the restore on close.
    val latestActions by rememberUpdatedState(actions)
    val preDjQueue = remember { actions.queue }
    val preDjIndex = remember { actions.queueIndex }
    var djReplacedQueue by remember { mutableStateOf(false) }
    fun restoreQueueAfterDj() {
        if (!djReplacedQueue || preDjQueue.isEmpty()) return
        djReplacedQueue = false
        val curId = latestActions.currentTrack?.id
        val restored = preDjQueue
            .drop((preDjIndex + 1).coerceIn(0, preDjQueue.size))
            .filter { it.id != curId }
        latestActions.restoreUpcomingAfterDj(restored)
    }
    DisposableEffect(Unit) { onDispose {
        djVoice.stop(); DjPools.disarm(); restoreQueueAfterDj()
        // Any close path (DJ pill tap, system back) disposes
        // this screen; unlock the player pill only if DJ
        // actually talked this visit.
        if (talked) DjSession.pillUnlocked = true
    } }
    val upcoming = if (actions.queueIndex + 1 < actions.queue.size)
        actions.queue.drop(actions.queueIndex + 1) else emptyList()
    val comingArtists = run {
        val seen = mutableSetOf(actions.currentTrack?.displayArtist?.lowercase() ?: "")
        val out = mutableListOf<String>()
        for (t in upcoming) {
            if (seen.add(t.displayArtist.lowercase())) out.add(t.displayArtist)
            if (out.size == 2) break
        }
        out
    }
    // Fresh entry mid-song (Claude DJ spec): the current song
    // finishes first -- no pause, no talk-over. The DJ set is
    // fetched and installed as the upcoming queue behind it;
    // set 1 commentary plays at the boundary (DjSetWatcher)
    // when the first DJ track starts. Cold entry keeps the old
    // shape: opening sound, set 1 commentary, then play.
    // Server metadata (per-set commentary/diagnostic) is
    // consumed when present; a plain feed is chunked into
    // mini-sets with generated commentary (DjPools).
    fun start() {
        if (loading) return
        val gen = DjPools.sessionGeneration
        scope.launch {
            var plan: DjFeedPlan? = null
            loading = true; failed = false
            // Real server contract (2026-12-22):
            // GET /dj/feed?sets=4&talk=normal|less|off ->
            // sets[] {n, items, counts, diagnostic, commentary,
            // speak} + flat items (dj_pool/dj_set) + diagnostics.
            // Fall back to the plain home feed if /dj/feed is
            // unavailable (e.g. server restart not landed yet) so
            // DJ never breaks; DjPools chunks it into mini-sets.
            runCatching {
                Api.get("dj/feed", mapOf("sets" to "4",
                    "talk" to Api.djTalkMode))
            }.onSuccess { o ->
                val parsed = DjPools.parseFeed(o)
                if (parsed.tracks.isNotEmpty()) plan = parsed
            }
            if (plan == null) {
                runCatching {
                    Api.get("feed", mapOf("user_id" to actions.userId,
                        "section" to "home", "k" to "30"))
                }.onSuccess { o ->
                    val parsed = DjPools.parseFeed(o)
                    if (parsed.tracks.isEmpty()) failed = true
                    else plan = parsed
                }.onFailure { failed = true }
            }
            loading = false
            // Closed / explicit play during the fetch ended the
            // session (disarm bumped the generation): never
            // install the DJ queue behind the user's pick.
            if (gen != DjPools.sessionGeneration) return@launch
            val djPlan = plan
            if (actions.currentTrack != null) {
                // Mid-song: current finishes, then the DJ set.
                if (djPlan != null) {
                    djReplacedQueue = true
                    // Replace upcoming behind the playing song
                    // (same timeline edit as queue restore).
                    actions.restoreUpcomingAfterDj(djPlan.tracks)
                    DjPools.arm(djPlan, firstSetAnnounced = false,
                        seed = lineSeed)
                        .forEach { djVoice.prefetch(it) }
                    phase = 1
                } else if (upcoming.isNotEmpty()) {
                    // Feed failed: mini-sets over the existing
                    // upcoming queue, nothing replaced.
                    failed = false
                    DjPools.arm(DjPools.planFromTracks(upcoming),
                        firstSetAnnounced = false, seed = lineSeed)
                        .forEach { djVoice.prefetch(it) }
                    phase = 1
                } else {
                    // Nothing lined up: say so (ducked, song keeps
                    // playing), Switch retries the fetch.
                    if (DjPools.talkMode() != DjTalkMode.OFF) {
                        talked = true
                        djVoice.speak("Hi, I'm your DJ. I could not " +
                            "line up songs. Hit Switch to try again.")
                    }
                    phase = 2
                }
                return@launch
            }
            // Cold entry: commentary before set 1, then play.
            delay(350)  // let the opening hit land
            if (djPlan == null) {
                if (DjPools.talkMode() != DjTalkMode.OFF) {
                    talked = true
                    djVoice.speak("Hi, I'm your DJ. I could not " +
                        "line up songs. Hit Switch to try again.")
                }
                phase = 2
                return@launch
            }
            val commentaries = DjPools.arm(djPlan,
                firstSetAnnounced = true, seed = lineSeed)
            commentaries.drop(1).forEach { djVoice.prefetch(it) }
            val artists = djPlan.tracks.map { it.displayArtist }
                .distinctBy { it.lowercase() }.take(2)
            val line = djPlan.sets.firstOrNull()?.commentary
                ?: DJLines.opening(artists, djPlan.tracks.size, lineSeed)
            if (DjPools.shouldTalk(1) &&
                djPlan.sets.firstOrNull()?.speak != false) {
                talked = true
                djVoice.speak(line)
            }
            phase = 2
            djReplacedQueue = true
            actions.playQueueFromDj(djPlan.tracks, 0)
        }
    }
    LaunchedEffect(Unit) {
        // Warm voice cache: pivot + failed lines are pregen
        // server-side; prefetch makes Switch instant.
        val nextArtist = upcoming.firstOrNull()?.displayArtist
        for (i in 1..3) djVoice.prefetch(
            DJLines.pivot(nextArtist, lineSeed + i))
        djVoice.prefetch("Hi, I'm your DJ. I could not line up " +
            "songs. Hit Switch to try again.")
        // Opening heartbeat only on cold entry; mid-song the
        // current song finishes untouched.
        if (actions.currentTrack == null) playDjOpeningSound(djCtx)
        start()
    }
    val headline = when (phase) {
        0 -> "Hi, I'm your DJ."
        1 -> if (actions.currentTrack != null) "After this song:"
            else "Coming up:"
        else -> listOf("Playing now.", "Locked in.", "Keeping it rolling.", "This one's yours.")[(switchCount) % 4]
    }
    val subline = when (phase) {
        0 -> {
            val hour = java.util.Calendar.getInstance().get(java.util.Calendar.HOUR_OF_DAY)
            val greet = when { hour < 5 -> "Late night session."; hour < 12 -> "Morning session."
                hour < 18 -> "Afternoon session."; else -> "Evening session." }
            if (upcoming.isNotEmpty()) "$greet We got ${upcoming.size} songs coming up."
            else "$greet We got tons of songs coming up."
        }
        1 -> when {
            comingArtists.size >= 2 -> "${comingArtists[0]}, then ${comingArtists[1]}. Same scene, keeping it locked."
            comingArtists.size == 1 -> "${comingArtists[0]} next. Same scene, keeping it locked."
            else -> "More from this scene, queued behind this one."
        }
        else -> if (switchCount > 0) "Switched. Don't like it? Hit Switch again."
            else "Don't like it? Hit Switch."
    }
    Column(Modifier.fillMaxSize().background(Color.Black)
        .padding(horizontal = 24.dp).testTag("dj_screen")) {
        Spacer(Modifier.height(18.dp))
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Image(painterResource(R.drawable.themis_wave_logo),
                contentDescription = "THEMIS",
                modifier = Modifier.size(width = 44.dp, height = 28.dp))
            Spacer(Modifier.weight(1f))
            Box(Modifier.clip(RoundedCornerShape(99.dp))
                .clickable { restoreQueueAfterDj(); onClose() }
                .padding(horizontal = 22.dp, vertical = 9.dp)
                .testTag("dj_close")) {
                Text("DJ", color = Color.White, fontSize = 14.sp,
                    fontWeight = FontWeight.Medium)
            }
        }
        DjDotRing(actions.playerPlaying,
            Modifier.fillMaxWidth().height(340.dp).padding(top = 26.dp))
        Text(headline, color = Color.White, fontSize = 34.sp, lineHeight = 38.sp,
            fontWeight = FontWeight.Bold, letterSpacing = (-0.8).sp,
            modifier = Modifier.testTag("dj_headline"))
        Spacer(Modifier.height(8.dp))
        Text(subline, color = Color.White.copy(alpha = 0.72f), fontSize = 16.sp,
            modifier = Modifier.testTag("dj_subline"))
        // Pool diagnostic from the server feed, when provided
        // (also logged via Api.logProof on arm/boundary).
        DjPools.diagnostic?.let { diag ->
            Spacer(Modifier.height(6.dp))
            Text(diag, color = Color.White.copy(alpha = 0.45f),
                fontSize = 12.sp, modifier = Modifier.testTag("dj_diagnostic"))
        }
        val cur = actions.currentTrack
        if (cur != null) {
            Spacer(Modifier.height(30.dp))
            Text("Now playing", color = Color.White.copy(alpha = 0.55f), fontSize = 13.sp)
            Text(cleanTitle(cur.title), color = Color.White, fontSize = 24.sp,
                fontWeight = FontWeight.Bold, maxLines = 1,
                overflow = TextOverflow.Ellipsis)
            Text(cur.displayArtist, color = Color.White.copy(alpha = 0.72f),
                fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            upcoming.firstOrNull()?.let { next ->
                Spacer(Modifier.height(10.dp))
                Text("Next: ${next.displayArtist} — same scene",
                    color = Color.White.copy(alpha = 0.72f), fontSize = 14.sp,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Spacer(Modifier.height(8.dp))
            Box(Modifier.fillMaxWidth().height(2.dp)
                .background(Color.White.copy(alpha = 0.25f))) {
                Box(Modifier.fillMaxWidth(actions.playerProgress.coerceIn(0f, 1f))
                    .height(2.dp).background(Color.White))
            }
        } else if (loading) {
            Spacer(Modifier.height(30.dp))
            Text("Lining up your songs…", color = Color.White.copy(alpha = 0.72f),
                fontSize = 15.sp)
        } else if (failed) {
            Spacer(Modifier.height(30.dp))
            Text("Could not line up songs. Hit Switch to try again.",
                color = Color.White.copy(alpha = 0.72f), fontSize = 15.sp)
        }
        Spacer(Modifier.weight(1f))
        Row(Modifier.fillMaxWidth()) {
            Spacer(Modifier.weight(1f))
            Box(Modifier.clip(RoundedCornerShape(99.dp)).background(Color.White)
                .clickable {
                    if (switching) return@clickable
                    switchCount++; phase = 2
                    if (actions.currentTrack == null) {
                        start()
                    } else {
                        switching = true
                        val nextArtist = upcoming.firstOrNull()?.displayArtist
                        if (actions.playerPlaying) actions.togglePlayer()
                        scope.launch {
                            // Switch = next mini-set when armed;
                            // plain-next + pivot otherwise.
                            val target = DjPools.nextSet(
                                actions.queue, actions.queueIndex)
                            if (target != null) {
                                val (idx, set) = target
                                DjPools.markAnnounced(set)
                                set.diagnostic?.let {
                                    Api.logProof("dj $it")
                                }
                                try {
                                    if (set.speak &&
                                        DjPools.shouldTalk(set.number)) {
                                        set.commentary?.let {
                                            talked = true
                                            djVoice.speak(it)
                                        }
                                    }
                                } finally {
                                    // Closing DJ during commentary
                                    // must not cancel the switch
                                    // (CI 51183473360: seek lost).
                                    actions.seekToQueueIndex(idx)
                                }
                            } else {
                                try {
                                    if (DjPools.talkMode() !=
                                        DjTalkMode.OFF) {
                                        talked = true
                                        djVoice.speak(DJLines.pivot(
                                            nextArtist,
                                            lineSeed + switchCount))
                                    }
                                } finally {
                                    actions.nextPlayer()
                                    actions.togglePlayer()
                                }
                            }
                            switching = false
                        }
                    }
                }
                .padding(horizontal = 26.dp, vertical = 15.dp)
                .testTag("dj_switch")) {
                Text("DJ Switch", color = Color.Black, fontSize = 16.sp,
                    fontWeight = FontWeight.Bold)
            }
        }
        Spacer(Modifier.height(34.dp))
    }
}

@Composable
private fun DjDotRing(playing: Boolean, modifier: Modifier = Modifier) {
    var tick by remember { mutableLongStateOf(0L) }
    LaunchedEffect(Unit) {
        while (true) { tick = System.currentTimeMillis(); delay(33) }
    }
    Canvas(modifier) {
        val t = tick / 1000.0
        val centre = Offset(size.width / 2, size.height / 2)
        val base = minOf(size.width, size.height) * 0.36f
        val dots = 110
        for (i in 0 until dots) {
            val a = i.toDouble() / dots * 2 * Math.PI
            val morph = 1.0 + 0.16 * sin(a * 2 + t * 0.55) + 0.10 * sin(a * 3 - t * 0.38)
            val r = base * morph
            val p = Offset(centre.x + (kotlin.math.cos(a) * r).toFloat(),
                centre.y + (kotlin.math.sin(a) * r * 0.92).toFloat())
            val wave = Math.pow(0.5 + 0.5 * sin(a * 2 - t * 1.6), 3.0)
            drawCircle(Color.White.copy(alpha = (0.22 + 0.78 * wave).toFloat()),
                radius = (1.1 + 3.4 * wave).toFloat() * density, center = p)
        }
        for (i in 0 until 26) {
            val seed = i * 2.399963
            val a = seed + t * 0.02
            val r = base * (1.25 + 0.35 * sin(seed * 7))
            drawCircle(Color.White.copy(alpha = 0.35f), radius = density,
                center = Offset(centre.x + (kotlin.math.cos(a) * r).toFloat(),
                    centre.y + (kotlin.math.sin(a) * r * 0.92).toFloat()))
        }
        val bars = 13
        val barScale = minOf(1f, size.width / (185f * density))
        val barW = 3.5f * density * barScale; val gap = 9f * density * barScale
        val totalW = bars * barW + (bars - 1) * gap
        for (i in 0 until bars) {
            val amp = if (playing) 0.35 + 0.65 * kotlin.math.abs(sin(t * 2.6 + i * 0.85)) else 0.3
            val h = ((14 + 34 * amp * (1 - kotlin.math.abs(i - 6) / 9.0)) * density * barScale).toFloat()
            val x = centre.x - totalW / 2 + i * (barW + gap)
            drawRoundRect(Color.White, topLeft = Offset(x, centre.y - h / 2),
                size = Size(barW, h),
                cornerRadius = androidx.compose.ui.geometry.CornerRadius(barW / 2, barW / 2))
        }
    }
}

/** Static DJ card art (approved mockup): upright dot oval, dots
 *  largest bottom-left, 13 thin light bars. Morph ring stays on
 *  the DJ screen only -- at card size it distorts into a blob. */
@Composable
private fun DjCardArt(modifier: Modifier = Modifier) {
    Canvas(modifier) {
        val cx = size.width * 0.46f; val cy = size.height * 0.46f
        val rx = size.width * 0.30f; val ry = size.height * 0.38f
        val dots = 90
        for (i in 0 until dots) {
            val a = i.toDouble() / dots * 2 * Math.PI
            val p = Offset(cx + (kotlin.math.cos(a) * rx).toFloat(),
                cy + (kotlin.math.sin(a) * ry).toFloat())
            // largest at bottom-left (a ~ 135deg in screen coords)
            val d = kotlin.math.abs(kotlin.math.sin((a - 2.36) / 2))
            val wave = Math.pow(1.0 - d, 3.0)
            drawCircle(Color.White.copy(alpha = (0.25 + 0.75 * wave).toFloat()),
                radius = (0.8 + 2.6 * wave).toFloat() * density, center = p)
        }
        val bars = 13
        val barW = size.width * 0.012f; val gap = size.width * 0.038f
        val totalW = bars * barW + (bars - 1) * gap
        val heights = listOf(0.10f,0.14f,0.18f,0.22f,0.26f,0.30f,0.32f,
            0.30f,0.26f,0.22f,0.18f,0.14f,0.10f)
        for (i in 0 until bars) {
            val h = size.height * heights[i]
            val x = cx - totalW / 2 + i * (barW + gap)
            drawRoundRect(Color.White, topLeft = Offset(x, cy - h / 2),
                size = Size(barW, h),
                cornerRadius = androidx.compose.ui.geometry.CornerRadius(barW / 2, barW / 2))
        }
    }
}

// ---------------------------------------------------------------- mood row

/** One Home mood card. The look is fixed per mood (mockup order):
 *  mosaic / hero-blur / film-strip / diagonal / diagonal-grid /
 *  waveform — the stacked style is deliberately not used. */
data class Mood(val key: String, val name: String, val sub: String,
                val look: CoverLook)

private fun moodLook(key: String, style: CoverStyle, pattern: CoverPattern,
                     a: Color, b: Color) =
    CoverLook(style, pattern, a, b, stableCoverHash("mood:$key"))

private val Moods = listOf(
    Mood("slow-morning", "Slow Morning", "soft start",
        moodLook("slow-morning", CoverStyle.MOSAIC, CoverPattern.WAVES,
            Color(0xFFF2C078), Color(0xFFB85C38))),
    Mood("locked-in", "Locked In", "focus flow",
        moodLook("locked-in", CoverStyle.HERO_BLUR, CoverPattern.DOTS,
            Color(0xFF5B7BF0), Color(0xFF14143C))),
    Mood("night-drive", "Night Drive", "after dark",
        moodLook("night-drive", CoverStyle.FILM_STRIP, CoverPattern.STRIPES,
            Color(0xFF3A3A7A), Color(0xFF8A8AD0))),
    Mood("heartbreak", "Heartbreak", "in your feelings",
        moodLook("heartbreak", CoverStyle.DIAGONAL, CoverPattern.HALFTONE,
            Color(0xFFFF5C8A), Color(0xFF57122E))),
    Mood("gym-mode", "Gym Mode", "no skips",
        moodLook("gym-mode", CoverStyle.DIAGONAL, CoverPattern.GRID,
            Color(0xFFFFC81E), Color(0xFFC23A12))),
    Mood("afrobeats-heat", "Afrobeats Heat", "outside energy",
        moodLook("afrobeats-heat", CoverStyle.WAVEFORM, CoverPattern.CHECKER,
            Color(0xFF1FA85C), Color(0xFF0B4A2E))),
)

/** "Pick a mood. Press play." Tap (card or its overlapping play
 *  button) fetches GET /mood/{key} {name, items:[tracks]} and plays
 *  the queue from the top. Fetched track art then fills the card. */
@Composable
fun MoodRow(actions: Actions, artPool: List<String?> = emptyList()) {
    val scope = rememberCoroutineScope()
    var loadingKey by remember { mutableStateOf<String?>(null) }
    var artByKey by remember { mutableStateOf<Map<String, List<String?>>>(emptyMap()) }
    fun play(mood: Mood) {
        if (loadingKey != null) return
        loadingKey = mood.key
        scope.launch {
            runCatching { Api.get("mood/${mood.key}") }
                .onSuccess { o ->
                    val tracks = o.optJSONArray("items").tracks()
                    if (tracks.isEmpty()) {
                        actions.toast("No songs for ${mood.name} yet")
                    } else {
                        artByKey = artByKey + (mood.key to
                            tracks.take(4).map { it.art(480) })
                        actions.playQueue(tracks, 0)
                    }
                }
                .onFailure {
                    actions.toast((it as? ApiException)?.message
                        ?: "Could not load ${mood.name}")
                }
            loadingKey = null
        }
    }
    val screenW = androidx.compose.ui.platform.LocalConfiguration.current.screenWidthDp
    val cardDp = shelfCardDp(screenW).dp
    val cardRadius = 6
    Column(Modifier.padding(bottom = 24.dp).testTag("mood_row")) {
        Column(Modifier.padding(horizontal = 18.dp)) {
            Text("Pick a mood. Press play.", color = Color.White,
                fontSize = 22.sp, lineHeight = 26.sp, fontWeight = FontWeight.Bold,
                letterSpacing = (-0.3).sp,
                modifier = Modifier.testTag("mood_title"))
            Text("Songs for each mood", color = ShelfGrey, fontSize = 13.5.sp)
        }
        Spacer(Modifier.height(12.dp))
        LazyRow(Modifier.fillMaxWidth(),
            contentPadding = PaddingValues(horizontal = 18.dp),
            horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            // DJ first card (Excel 2026-12-20): C dots morph ring +
            // light bars, silver/white gradient on black, play
            // circle bottom-right, no text on card.
            // Bundle178: DJ scrapped (flag off, code kept for 179
            // deletion). Circle takes the first mood-row slot.
            if (ThemisFlags.CIRCLE_ENABLED) item(key = "circle") {
                CircleHomeCard(Modifier.width(cardDp)) {
                    actions.openDest(Dest.Circle())
                }
            }
            if (ThemisFlags.DJ_ENABLED) item(key = "dj") {
                Column(Modifier.width(cardDp)
                    .clickable { actions.openDest(Dest.DJ) }
                    .testTag("home_dj_button")) {
                    Box(Modifier.size(cardDp)
                        .clip(RoundedCornerShape(cardRadius.dp))
                        .background(Brush.verticalGradient(listOf(
                            Color(0xFF1B1B1F), Color(0xFF121212),
                            Color(0xFF3A3A40), Color(0xFFE8E8EC))))) {
                        DjCardArt(Modifier.fillMaxSize())
                    }
                    CardTextStack(type = "Playlist", title = "DJ",
                        sub = "your personal DJ")
                }
            }
            itemsIndexed(Moods, key = { _, it -> it.key }) { moodIndex, mood ->
                Column(Modifier.width(cardDp).clickable { play(mood) }
                    .testTag("mood_${mood.key}")) {
                    // Bundle185 (Excel Dec 26): real cover art
                    // collage from loaded shelves, never a
                    // generated pattern, no white play overlay;
                    // labels below the art.
                    val fetched = artByKey[mood.key].orEmpty()
                    val pool = (fetched + artPool)
                        .filterNotNull().filter { it.isNotBlank() }
                        .distinct()
                    val start = if (pool.isEmpty()) 0
                        else (moodIndex * 4) % pool.size
                    val covers = (pool.drop(start) + pool.take(start))
                        .take(4)
                    // Bundle191: gradient A cover with the mood
                    // name on the card (was a cover collage).
                    Box(Modifier.size(cardDp)
                        .clip(RoundedCornerShape(cardRadius.dp))
                        .testTag("mood_cover_${mood.key}")) {
                        // 0.5.56: exact iOS mood tile --
                        // GradientCover(key: mood.key,
                        // title: name, sub: sub), fixed mood
                        // palette + THEMIS/title/sub on tile.
                        GradientCover(coverKey = mood.key,
                            seed = mood.key,
                            title = mood.name, sub = mood.sub,
                            modifier = Modifier.fillMaxSize())
                        if (loadingKey == mood.key) {
                            // 2026-12-30: THEMIS wavy loader only --
                            // last Material spinner removed (loading
                            // circle + spinner duplicate class).
                            WavyLoader(
                                Modifier.align(Alignment.Center))
                        }
                    }
                    CardTextStack(type = "Playlist", title = mood.name,
                        sub = mood.sub)
                }
            }
        }
    }
}

// ---------------------------------------------------------------- home

/** Bundle185 Made-for-you feature card: full width, deep
 *  art-derived background, cover thumb, title 16/700, source and
 *  song line 13.5, Preview pill + white play circle. Rendered
 *  only for a shelf the server actually marks made-for-you
 *  (kind or title); with no such shelf Home shows none rather
 *  than faking one from an ordinary shelf. */
@Composable
fun MadeForYouFeatureCard(shelf: Shelf, actions: Actions, rowWidth: androidx.compose.ui.unit.Dp? = null) {
    val first = shelf.items.firstOrNull() ?: return
    val bg = deepTint(rememberCoverColor(first.art(480)))
    Column((if (rowWidth != null) Modifier.width(rowWidth)
            else Modifier.padding(start = 18.dp, end = 18.dp, bottom = 24.dp))
        .clip(RoundedCornerShape(9.dp)).background(bg)
        .clickable { actions.playQueue(shelf.items, 0) }
        .padding(16.dp)
        .testTag("home_feature_card")) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Cover(first.art(480), Modifier.size(72.dp), radius = 6,
                desc = first.title, border = false,
                fallbacks = first.artFallbacks())
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f)) {
                Text(shelf.title, color = Color.White, fontSize = 16.sp,
                    lineHeight = 20.sp, fontWeight = FontWeight.Bold,
                    maxLines = 2, overflow = TextOverflow.Ellipsis)
                shelf.subtitle?.let {
                    Text(it, color = Color.White.copy(alpha = 0.75f),
                        fontSize = 13.5.sp, lineHeight = 17.sp,
                        maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
                Text("${first.title} \u00b7 ${first.displayArtist}",
                    color = Color.White.copy(alpha = 0.75f),
                    fontSize = 13.5.sp, lineHeight = 17.sp,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        Spacer(Modifier.height(14.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.clip(RoundedCornerShape(99.dp))
                .background(Color.White.copy(alpha = 0.18f))
                .clickable { actions.playQueue(shelf.items, 0) }
                .padding(horizontal = 14.dp, vertical = 7.dp)
                .testTag("home_feature_preview")) {
                Text("Preview", color = Color.White, fontSize = 12.5.sp,
                    fontWeight = FontWeight.Medium, maxLines = 1)
            }
            Spacer(Modifier.weight(1f))
            CoverPlayButton(shelf.title, size = 44) {
                actions.playQueue(shelf.items, 0)
            }
        }
    }
}

@Composable
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class,
    ExperimentalFoundationApi::class)
fun HomeScreen(me: JSONObject, actions: Actions) {
    val homeCtx = androidx.compose.ui.platform.LocalContext.current
    // Bundle198 cold cache: paint last good shelves instantly
    // on a cold open; live fetch replaces them below.
    var shelves by remember {
        mutableStateOf(ColdCache.loadHome(homeCtx)) }
    var charts by remember { mutableStateOf<List<ChartRow>>(emptyList()) }
    var loading by remember { mutableStateOf(shelves.isEmpty()) }
    var error by remember { mutableStateOf("") }
    var offset by remember { mutableIntStateOf(3) }
    var hasMore by remember { mutableStateOf(true) }
    var loadingMore by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val name = me.optStr("display_name").ifBlank { me.optStr("username") }
    // Bundle185 top-row filter chips (Excel Dec 26).
    var homeFilter by remember { mutableStateOf("All") }
    val wash = rememberCoverColor(
        shelves.firstOrNull { it.items.isNotEmpty() }?.items?.firstOrNull()?.art(240))

    // Bundle195: pull-to-refresh on Home; the Blend row
    // reloads with it (refreshKey) and on appear.
    var refreshing by remember { mutableStateOf(false) }
    var blendRefresh by remember { mutableIntStateOf(0) }
    // deferCharts: boot only. Charts sit below the fold and
    // are additive (failure hides the rows, never Home), so
    // they wait behind shelves; pull-to-refresh loads at once.
    // The old code also fired chartsHome twice concurrently
    // (here + LaunchedEffect), both missing the 60s cache.
    fun load(deferCharts: Boolean = false) {
        loading = true; error = ""
        scope.launch {
            runCatching { Api.home(actions.userId) }
                .onSuccess { shelves = honestShelves(it, actions.ownArtists); ColdCache.saveHome(homeCtx, shelves); if (shelves.isEmpty()) error = "Nothing here yet — like some songs and follow artists." }
                .onFailure { error = (it as? ApiException)?.message ?: "Could not load your home." }
            loading = false
            refreshing = false
        }
        scope.launch {
            if (deferCharts) delay(2_500)
            runCatching { Api.chartsHome() }.onSuccess { charts = it.rows }
        }
    }
    LaunchedEffect(actions.userId) { load(deferCharts = true) }

    val quick = shelves.flatMap { it.items }.distinctBy { it.videoId }.take(6)

    // Status-bar bleed (0.5.11): wash header draws up behind the
    // transparent status bar (no black band); foreground keeps
    // its exact position via the added top padding.
    val statusTopDp = with(androidx.compose.ui.platform.LocalDensity.current) {
        WindowInsets.statusBars.getTop(this).toDp()
    }
    var headerH by remember { mutableIntStateOf(0) }
    val headerDp = with(androidx.compose.ui.platform.LocalDensity.current) {
        headerH.toDp()
    }
    // Bundle195: profile+chips row scrolls away (not sticky)
    // and the wash goes with it -- the fixed wash layer used
    // to stay pinned behind the status bar while the row
    // scrolled under it. Wash alpha/height now follow the
    // list scroll until the header is gone.
    val homeListState = rememberLazyListState()
    val headerScrollPx = if (homeListState.firstVisibleItemIndex == 0)
        homeListState.firstVisibleItemScrollOffset else headerH
    val washFrac = if (headerH > 0)
        (1f - headerScrollPx.toFloat() / headerH).coerceIn(0f, 1f)
        else 0f
    Box(Modifier.fillMaxSize()) {
        if (headerH > 0 && washFrac > 0f) Box(Modifier.fillMaxWidth()
            .height((headerDp + statusTopDp) * washFrac)
            .offset(y = -statusTopDp)
            .background(Brush.verticalGradient(
                listOf(wash.copy(alpha = 0.55f * washFrac), Bg))))
        if (refreshing) {
            // iOS ThemisPullRefresh exact (Loading.swift): one
            // white WavyLoader in a glass capsule, padding h16
            // v9, topPadding 14. Was an invented wave-logo pulse
            // (0.86-1.08, 520ms) no iOS surface uses (Excel
            // Dec 30: loading animation "so ass"). Pull-distance
            // opacity/scale (pull/55, 0.7+0.3x) needs pull state
            // PullToRefreshBox does not expose; refreshing state
            // is opacity 1 / scale 1 on iOS too.
            Box(Modifier.fillMaxWidth()
                .padding(top = statusTopDp + 14.dp)
                .testTag("home_refresh_wave"),
                Alignment.Center) {
                Box(Modifier.clip(RoundedCornerShape(99.dp))
                    .themisSurface(RoundedCornerShape(99.dp),
                        CardRaised, alpha = 0.86f, lighten = 0.10f)
                    .padding(horizontal = 16.dp, vertical = 9.dp)) {
                    WavyLoader()
                }
            }
        }
    androidx.compose.material3.pulltorefresh.PullToRefreshBox(
        isRefreshing = refreshing,
        onRefresh = {
            refreshing = true
            blendRefresh++
            load()
        },
        modifier = Modifier.fillMaxSize(),
        // Bundle201: no Material spinner -- THEMIS wave
        // loading animation overlay below owns refresh.
        indicator = {},
    ) {
    LazyColumn(state = homeListState, modifier = Modifier.fillMaxSize()) {
        // Bundle201: header pinned, fully transparent --
        // content scrolls under it, no black block.
        stickyHeader(key = "home_header") {
            Box(Modifier.fillMaxWidth()
                .background(Color.Transparent)
                .onSizeChanged { headerH = it.height }) {
                // Bundle185 (Excel Dec 26 17:38, "Spotify dont
                // look like this"): no PERSONAL RADIO pill, no
                // giant Home title, no "Made from what you
                // actually play." Top row = avatar + THEMIS
                // chips All/Music/Blend/Circle; content starts
                // right below. Avatar -> You (Settings there).
                Row(Modifier.padding(horizontal = 18.dp, vertical = 10.dp)
                    .testTag("home_title"),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    val pic = Api.mediaUrl(me.optStr("picture").ifBlank { null })
                    Box(Modifier.size(36.dp).clip(CircleShape)
                        .background(Highlight)
                        .clickable { actions.openDest(Dest.Settings) }
                        .testTag("home_avatar"), Alignment.Center) {
                        if (pic != null) {
                            Cover(pic, Modifier.fillMaxSize(), radius = 99)
                        } else {
                            Text(name.take(1).uppercase().ifBlank { "T" },
                                color = Color.White,
                                fontWeight = FontWeight.Bold)
                        }
                    }
                    listOf("All", "Music", "Blend", "Circle").forEach { chip ->
                        val selected = homeFilter == chip
                        Box(Modifier.clip(RoundedCornerShape(99.dp))
                            .background(if (selected) Color.White else Card)
                            .clickable { homeFilter = chip }
                            .padding(horizontal = 14.dp, vertical = 8.dp)
                            .testTag("home_chip_${chip.lowercase()}")) {
                            Text(chip,
                                color = if (selected) Bg else Color.White,
                                fontSize = 13.5.sp,
                                fontWeight = if (selected)
                                    FontWeight.Bold else FontWeight.Medium,
                                maxLines = 1)
                        }
                    }
                }
            }
        }
        if (loading && shelves.isEmpty()) {
            item { ShelfSkeleton(); ShelfSkeleton() }
        }
        item { LoadingOrError(false, if (shelves.isEmpty()) error else "") { load() } }
        if (quick.isNotEmpty() && (homeFilter == "All" || homeFilter == "Music")) {
            item {
                Column(Modifier.padding(horizontal = 18.dp, vertical = 6.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    quick.chunked(2).forEach { pair ->
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            pair.forEach { t ->
                                Row(
                                    Modifier.weight(1f).height(48.dp)
                                        .clip(RoundedCornerShape(12.dp)).background(Card)
                                        .clickable {
                                            actions.playQueue(quick, quick.indexOf(t))
                                        }.padding(end = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically) {
                                    Cover(t.art(240), Modifier.size(48.dp), radius = 8,
                                        desc = t.title, trimBars = true,
                                        fallbacks = t.artFallbacks())
                                    Spacer(Modifier.width(10.dp))
                                    Text(cleanTitle(t.title), color = Color.White, fontSize = 13.sp,
                                        lineHeight = 16.sp,
                                        fontWeight = FontWeight.Medium, maxLines = 2,
                                        overflow = TextOverflow.Ellipsis)
                                }
                            }
                            if (pair.size == 1) Spacer(Modifier.weight(1f))
                        }
                    }
                }
                Spacer(Modifier.height(14.dp))
            }
        }
        if (homeFilter == "All" || homeFilter == "Music") item {
            MoodRow(actions, artPool = shelves.flatMap { it.items }
                .distinctBy { it.videoId }.map { it.art(480) })
        }
        if (homeFilter == "Circle") item {
            // Circle chip: the Circle entry alone, full row.
            val cardDp = shelfCardDp(
                androidx.compose.ui.platform.LocalConfiguration.current
                    .screenWidthDp).dp
            Row(Modifier.padding(start = 18.dp, end = 18.dp, bottom = 24.dp)) {
                CircleHomeCard(Modifier.width(cardDp),
                    refreshKey = blendRefresh) {
                    actions.openDest(Dest.Circle())
                }
            }
        }
        if (ThemisFlags.BLEND_ENABLED && (homeFilter == "All" || homeFilter == "Blend")) item(key = "blend_shelf") {
            BlendHomeShelf(
                refreshKey = blendRefresh,
                onOpenBlend = {
                    actions.openDest(Dest.BlendPlaylist(it))
                },
                onInvite = {
                    actions.openDest(Dest.BlendInvite())
                })
            Spacer(Modifier.height(24.dp))
        }
        // Bundle198: Release Radar / Daylist / Rediscover
        // rows when shelves do not already carry them.
        if (homeFilter == "All" || homeFilter == "Music")
            item(key = "parity198_rows") {
                Parity198HomeRows(actions, blendRefresh,
                    shelves.map { it.title.lowercase() }.toSet())
            }
        // Chart rows in server order: THEMIS, global, country.
        // Empty charts are already dropped by Api.chartsHome.
        items(if (homeFilter == "All" || homeFilter == "Music") charts else emptyList(), key = { it.key }) { row ->
            ChartRowSection(row, actions)
        }
        // Bundle190 mixes row: Mix 01-06 only, one horizontal row.
        val mixShelves = shelves.filter {
            (it.kind == "daily_mix" || it.kind == "top_mix") && it.items.isNotEmpty()
        }
        if ((homeFilter == "All" || homeFilter == "Music") && mixShelves.isNotEmpty()) {
            item(key = "your_mixes") {
                Column(Modifier.padding(bottom = 24.dp)) {
                    Text("Your mixes", color = Color.White, fontSize = 22.sp,
                        lineHeight = 26.sp, fontWeight = FontWeight.Bold,
                        letterSpacing = (-0.3).sp,
                        modifier = Modifier.padding(horizontal = 18.dp))
                    Spacer(Modifier.height(12.dp))
                    LazyRow(Modifier.fillMaxWidth(),
                        contentPadding = PaddingValues(horizontal = 18.dp),
                        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        items(mixShelves, key = { it.id }) { shelf ->
                            MadeForYouFeatureCard(shelf, actions, rowWidth = 320.dp)
                        }
                    }
                }
            }
        }
        itemsIndexed(if (homeFilter == "All" || homeFilter == "Music")
            shelves.filter { it !in mixShelves } else emptyList(),
            key = { _, shelf -> shelf.id }) { _, shelf ->
            val cardDp = shelfCardDp(
                androidx.compose.ui.platform.LocalConfiguration.current
                    .screenWidthDp).dp
            val madeForYou = shelf.items.isNotEmpty() &&
                (shelf.kind?.contains("made", ignoreCase = true) == true ||
                 shelf.kind?.contains("for_you", ignoreCase = true) == true ||
                 shelf.title.equals("Made for you", ignoreCase = true))
            if (madeForYou) {
                MadeForYouFeatureCard(shelf, actions)
            } else Column(Modifier.padding(bottom = 24.dp)) {
                val ledArtist = shelf.artist?.takeIf { it.isNotBlank() }
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 18.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (ledArtist != null) {
                        // Artist-led header (bundle185): round
                        // avatar 38, small grey lead-in, artist
                        // name 20/700. Tap opens the artist.
                        Row(Modifier.weight(1f)
                            .clickable { actions.openArtist(ledArtist) },
                            verticalAlignment = Alignment.CenterVertically) {
                            Cover(shelf.items.firstOrNull()?.art(240),
                                Modifier.size(38.dp), radius = 99,
                                desc = ledArtist, border = false,
                                fallbacks = shelf.items.firstOrNull()
                                    ?.artFallbacks().orEmpty())
                            Spacer(Modifier.width(12.dp))
                            Column {
                                Text("For fans of", color = ShelfGrey,
                                    fontSize = 13.sp, lineHeight = 16.sp,
                                    maxLines = 1)
                                Text(ledArtist, color = Color.White,
                                    fontSize = 20.sp, lineHeight = 24.sp,
                                    fontWeight = FontWeight.Bold,
                                    letterSpacing = (-0.3).sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis)
                            }
                        }
                    } else {
                        Column(Modifier.weight(1f)) {
                            Text(shelf.title, color = Color.White,
                                fontSize = 22.sp, lineHeight = 26.sp,
                                fontWeight = FontWeight.Bold,
                                letterSpacing = (-0.3).sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis)
                            shelf.subtitle?.let {
                                Text(it, color = ShelfGrey,
                                    fontSize = 13.5.sp, lineHeight = 17.sp,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                    if (shelf.items.isNotEmpty()) {
                        CoverPlayButton(shelf.title, size = 36) {
                            actions.playQueue(shelf.items, 0)
                        }
                    }
                }
                Spacer(Modifier.height(12.dp))
                if (shelf.artists.isNotEmpty() && shelf.items.isEmpty()) {
                    // Favorite artists: round art at full card
                    // size, name below (bundle185).
                    LazyRow(Modifier.fillMaxWidth(),
                        contentPadding = PaddingValues(horizontal = 18.dp),
                        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        items(shelf.artists) { (artistName, vid) ->
                            Column(
                                Modifier.width(cardDp)
                                    .clickable { actions.openArtist(artistName) },
                            ) {
                                Cover(vid?.let { Api.mediaUrl("artwork?video_id=$it&size=480") },
                                    Modifier.size(cardDp), radius = 999,
                                    desc = artistName, border = false)
                                CardTextStack(type = "Artist",
                                    title = artistName, sub = null)
                            }
                        }
                    }
                } else {
                    LazyRow(Modifier.fillMaxWidth(),
                        contentPadding = PaddingValues(horizontal = 18.dp),
                        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        itemsIndexed(shelf.items) { i, t ->
                            Column(
                                Modifier.width(cardDp)
                                    .clickable { actions.playQueue(shelf.items, i) }
                                    .testTag("track_${t.videoId ?: t.id}"),
                            ) {
                                Cover(t.art(480), Modifier.size(cardDp),
                                    radius = 6, desc = t.title,
                                    border = false,
                                    fallbacks = t.artFallbacks())
                                CardTextStack(type = "Song",
                                    title = t.title,
                                    sub = t.displayArtist)
                            }
                        }
                    }
                }
            }
        }
        if (shelves.isNotEmpty() && hasMore) {
            item {
                Box(Modifier.fillMaxWidth().padding(20.dp), Alignment.Center) {
                    if (loadingMore) WavyLoader() else PillBtn("More for you") {
                        if (loadingMore) return@PillBtn
                        loadingMore = true
                        scope.launch {
                            runCatching { Api.homeMore(actions.userId, offset) }
                                .onSuccess { (more, hm) ->
                                    shelves = shelves + honestShelves(more, actions.ownArtists)
                                    hasMore = hm
                                    offset += 3
                                }
                                .onFailure { hasMore = false }
                            loadingMore = false
                        }
                    }
                }
            }
        }
        item { Spacer(Modifier.height(16.dp)) }
    }
    }
    }
}

// ---------------------------------------------------------------- discover

/** Discover video gate: setting on, not app Data saver
 *  (quality=low), not system Data Saver (restrict-background). */
/**
 * Motion-art gate (Excel Dec 26): animated setting on, not app
 * Data saver, not system Data Saver, not Battery Saver. Blocked
 * = still cover, no /motion-art.mp4 request, so no server
 * conversion is triggered. Cached files are not played either.
 */
private fun motionArtAllowed(ctx: Context): Boolean {
    if (!Api.animatedArt || Api.quality == "low") return false
    val pm = ctx.getSystemService(PowerManager::class.java)
    if (pm != null && pm.isPowerSaveMode) return false
    val cm = ctx.getSystemService(ConnectivityManager::class.java)
    if (cm != null && cm.restrictBackgroundStatus ==
        ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED)
        return false
    return true
}

private fun discoverVideoAllowed(ctx: Context): Boolean {
    if (!Api.discoverVideo || Api.quality == "low") return false
    val cm = ctx.getSystemService(ConnectivityManager::class.java)
    if (cm != null && cm.restrictBackgroundStatus ==
        ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED)
        return false
    return true
}

/** Muted 240p video over the Discover cover (0.5.3). The audio
 *  preview stays the only audible owner; this layer is decorative:
 *  volume 0, forward buffer capped ~6s, seeked to the preview's
 *  start offset, cover underneath shows instantly and returns
 *  silently on any error or a >2s stall after first frame.
 *  Mounted only for the settled page, so a swipe cancels it and
 *  the next page is never prefetched. */
@Composable
private fun DiscoverVideoLayer(resolved: OnDeviceResolver.Resolved,
                               startMs: Long) {
    val ctx = LocalContext.current
    var ready by remember(resolved.url) { mutableStateOf(false) }
    var failed by remember(resolved.url) { mutableStateOf(false) }
    var bufferingSince by remember(resolved.url) { mutableLongStateOf(0L) }
    val exo = remember(resolved.url) {
        val http = DefaultHttpDataSource.Factory()
            .setDefaultRequestProperties(resolved.headers)
            .setConnectTimeoutMs(8_000).setReadTimeoutMs(8_000)
        ExoPlayer.Builder(ctx)
            // Decorative muted layer: never request audio focus, or
            // it pauses the real preview (same class as VideoView).
            .setAudioAttributes(
                androidx.media3.common.AudioAttributes.Builder()
                    .setUsage(androidx.media3.common.C.USAGE_MEDIA)
                    .setContentType(
                        androidx.media3.common.C.AUDIO_CONTENT_TYPE_MOVIE)
                    .build(), false)
            .setLoadControl(DefaultLoadControl.Builder()
                .setBufferDurationsMs(2_000, 6_000, 1_000, 1_000)
                .build())
            .setMediaSourceFactory(DefaultMediaSourceFactory(http))
            .build().apply {
                volume = 0f
                setMediaItem(MediaItem.fromUri(resolved.url))
                if (startMs > 0) seekTo(startMs)
                prepare()
                playWhenReady = true
            }
    }
    DisposableEffect(exo) {
        val listener = object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                when (state) {
                    Player.STATE_READY -> {
                        ready = true; bufferingSince = 0L
                    }
                    Player.STATE_BUFFERING -> {
                        if (ready && bufferingSince == 0L)
                            bufferingSince = System.currentTimeMillis()
                    }
                    Player.STATE_ENDED -> failed = true
                }
            }
            override fun onPlayerError(
                error: androidx.media3.common.PlaybackException) {
                failed = true
                Api.logProof("discover video error " +
                    "code=${error.errorCode}")
            }
        }
        exo.addListener(listener)
        onDispose {
            exo.removeListener(listener)
            exo.stop(); exo.release()
        }
    }
    // Stall >2s after first frame: hide, cover returns, audio
    // preview keeps playing untouched.
    LaunchedEffect(bufferingSince) {
        if (bufferingSince > 0L) {
            delay(2_100)
            if (bufferingSince > 0L &&
                exo.playbackState == Player.STATE_BUFFERING) {
                failed = true
                Api.logProof("discover video stall>2s cover fallback")
            }
        }
    }
    if (!failed) {
        AndroidView(
            factory = { c ->
                PlayerView(c).apply {
                    player = exo
                    useController = false
                    resizeMode = AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                    setShutterBackgroundColor(
                        android.graphics.Color.TRANSPARENT)
                }
            },
            modifier = Modifier.fillMaxSize()
                .graphicsLayer { alpha = if (ready) 1f else 0f }
                .testTag("discover_video"),
        )
    }
}

/** Bundle187 Discover borderless rail: Play/Pause keeps the white
 *  circle with black glyph ONLY; Like/Share/More are icon+label
 *  with shadow, no disc/border (Excel Dec 27). */
@Composable
private fun DiscoverPlayButton(playing: Boolean, tag: String,
                               onClick: () -> Unit) {
    Box(Modifier.size(48.dp).touch48()
        .buttonSemantics(if (playing) "Pause" else "Play")
        .clickable { onClick() }.testTag(tag),
        Alignment.Center) {
        Box(Modifier.size(44.dp).clip(CircleShape)
            .background(Color.White), Alignment.Center) {
            Icon(if (playing) KubaiIcons.Pause else KubaiIcons.Play,
                null, tint = Color.Black,
                modifier = Modifier.size(22.dp))
        }
    }
}

@Composable
private fun DiscoverRailIcon(icon: ImageVector, desc: String,
                             tag: String? = null,
                             onClick: () -> Unit) {
    Box(Modifier.size(48.dp).touch48()
        .buttonSemantics(desc)
        .clickable { onClick() }
        .then(if (tag != null) Modifier.testTag(tag) else Modifier),
        Alignment.Center) {
        Icon(icon, null, tint = Color.White,
            modifier = Modifier.size(26.dp))
    }
}

@Composable
fun DiscoverScreen(actions: Actions, player: PlayerUi, social: SocialMe?,
                   socialRevealed: Boolean, me: JSONObject,
                   covered: Boolean = false) {
    val ctx = LocalContext.current
    var songs by remember { mutableStateOf<List<Track>>(emptyList()) }
    var notes by remember { mutableStateOf<List<FriendNote>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    var friendsMode by remember { mutableStateOf(false) }
    var resolvingId by remember { mutableStateOf<String?>(null) }
    // Bundle187: rail Share / More>Share open the share sheet.
    var shareTrack by remember { mutableStateOf<Track?>(null) }
    var followingArtists by remember { mutableStateOf<Set<String>>(emptySet()) }
    var trendingRanks by remember { mutableStateOf<Map<String, Int>>(emptyMap()) }
    var likedFriends by remember { mutableStateOf<Map<String, List<SongBubble>>>(emptyMap()) }
    val scope = rememberCoroutineScope()

    fun load() {
        loading = true; error = ""
        scope.launch {
            var lastError: Throwable? = null
            for (section in listOf("discover", "discover", "home")) {
                // Bundle 183 slow load: 8s cap per attempt.
                // Api read timeout is 90s, so three serial
                // attempts could spin for minutes.
                val r = runCatching {
                    withTimeoutOrNull(8_000) {
                        Api.get("feed", mapOf(
                            "user_id" to actions.userId, "section" to section, "k" to "30",
                        )).optJSONArray("items").tracks()
                    } ?: throw java.io.IOException("discover feed timeout")
                }
                if (r.isSuccess && r.getOrThrow().isNotEmpty()) {
                    songs = r.getOrThrow(); lastError = null; break
                }
                lastError = r.exceptionOrNull()
                android.util.Log.w("THEMIS", "discover feed failed", lastError)
            }
            if (songs.isEmpty()) error = "Could not load Discover songs."
            loading = false
        }
        if (socialRevealed) scope.launch {
            runCatching { Api.friendNotes() }.onSuccess { notes = it }
        }
        // Rank badge is additive: a failure just shows no badge.
        scope.launch {
            runCatching { Api.trending() }.onSuccess { items ->
                trendingRanks = items.mapNotNull { item ->
                    item.track.videoId?.let { it to item.rank }
                }.toMap()
            }
        }
    }
    LaunchedEffect(Unit) { load() }

    // Friends feed = songs friends put in their notes. Real data only;
    // no notes, no Friends toggle, plain For You.
    val noteTracks = notes.filter { it.videoId.isNotBlank() && !it.isSelf }
        .distinctBy { it.videoId }
        .map { Track(id = it.videoId, videoId = it.videoId,
            title = it.title.ifBlank { "Unknown" }, artist = it.artist) }
    val pages = if (friendsMode && noteTracks.isNotEmpty()) noteTracks else songs
    val pagerState = rememberPagerState(pageCount = { pages.size })

    // Autoplay PREVIEW, iPhone contract: settling on a page
    // previews its best part on a SEPARATE player. The listener's
    // current song pauses (queue/current never replaced) and
    // resumes when Discover is left. Only the Play button starts
    // a song for real, from 0:00. (The old Android autoplay
    // hijacked Now Playing itself; browse-only then killed the
    // preview entirely.)
    val preview = remember { ExoPlayer.Builder(ctx).build() }
    var previewId by remember { mutableStateOf<String?>(null) }
    // Bundle187: which route the preview is on, so a dead direct
    // stream falls back to the proxy once and a dead proxy clears
    // "Previewing" instead of showing it over silence.
    var previewRoute by remember { mutableStateOf("") }
    var previewStartMs by remember { mutableLongStateOf(0L) }
    // Muted video layer for the settled page only (0.5.3).
    var videoFor by remember { mutableStateOf<String?>(null) }
    var videoResolved by remember {
        mutableStateOf<OnDeviceResolver.Resolved?>(null) }
    var videoStartMs by remember { mutableLongStateOf(0L) }
    // Resume snapshot taken once, when the first preview pauses
    // the current song; carried across the whole swipe chain so
    // leaving Discover still resumes it.
    var snapWasPlaying by remember { mutableStateOf(false) }
    var snapVideoId by remember { mutableStateOf<String?>(null) }
    var snapTaken by remember { mutableStateOf(false) }
    // Actions is rebuilt every recomposition; effects/dispose
    // must read the LATEST player state, not a stale capture.
    val latestActions by rememberUpdatedState(actions)
    // Bundle 183: the full player overlays Discover without
    // disposing it, so dispose alone cannot stop the preview
    // (and the per-page settle delay is not cancelled by the
    // cover either -- it would start under the player).
    val latestCovered by rememberUpdatedState(covered)
    // Bundle187 preview failure handling: direct error -> proxy
    // once; proxy/local error -> clear previewId so "Previewing"
    // never shows over silence.
    DisposableEffect(preview) {
        val listener = object : Player.Listener {
            override fun onPlayerError(
                error: androidx.media3.common.PlaybackException) {
                val vid = previewId ?: return
                Api.logProof("discover preview error route=" +
                    "$previewRoute code=${error.errorCode} vid=$vid")
                if (previewRoute == "direct") {
                    previewRoute = "proxy"
                    preview.setMediaItem(MediaItem.Builder()
                        .setUri(Uri.parse(Api.audioUrl(vid))).build())
                    preview.prepare()
                    if (previewStartMs > 0)
                        preview.seekTo(previewStartMs)
                    preview.play()
                } else {
                    preview.stop(); preview.clearMediaItems()
                    previewId = null; previewRoute = ""
                }
            }
        }
        preview.addListener(listener)
        onDispose { preview.removeListener(listener) }
    }
    fun stopPreview(resumePrevious: Boolean) {
        preview.stop(); preview.clearMediaItems()
        previewId = null; previewRoute = ""
        videoFor = null; videoResolved = null
        if (resumePrevious && snapTaken && snapWasPlaying &&
            actions.currentVideoId == snapVideoId &&
            !actions.playerPlaying) {
            actions.togglePlayer()
        }
        snapTaken = false; snapWasPlaying = false; snapVideoId = null
    }
    // Explicit main-player play (miniplayer / Now Playing) owns
    // playback: a preview must not keep sounding over it.
    LaunchedEffect(actions.playerPlaying, previewId) {
        if (actions.playerPlaying && previewId != null &&
            previewId != actions.currentVideoId) {
            // Sustained-play guard: starting a preview pauses the
            // main player, but playerPlaying lags that pause --
            // without the wait this observer killed every preview
            // the instant it started. A real takeover (miniplayer
            // play) stays playing past the guard; the preview's
            // own pause lands inside it and cancels the effect.
            delay(700)
            if (latestActions.playerPlaying && previewId != null &&
                previewId != latestActions.currentVideoId) {
                stopPreview(resumePrevious = false)
            }
        }
    }
    DisposableEffect(Unit) {
        onDispose {
            // Leaving Discover hands playback back.
            val acts = latestActions
            val resume = snapTaken && snapWasPlaying &&
                acts.currentVideoId == snapVideoId &&
                !acts.playerPlaying
            preview.stop(); preview.release()
            if (resume) acts.togglePlayer()
        }
    }
    fun startPreview(t: Track) {
        val previewVid = t.videoId
        Api.logProof("discover preview start vid=$previewVid")
        // Never start under the full-player cover (bundle 183).
        if (latestCovered) return
        if (previewVid.isNullOrBlank() || previewVid == previewId) return
        if (!snapTaken) {
            snapTaken = true
            snapWasPlaying = latestActions.playerPlaying
            snapVideoId = latestActions.currentVideoId
        }
        val durMs = t.durationMs ?: 0L
        val startMs = if (durMs > 90_000)
            (durMs * 3 / 10).coerceIn(20_000L, 60_000L) else 0L
        if (previewVid == latestActions.currentVideoId) {
            preview.stop(); preview.clearMediaItems()
            if (!latestActions.playerPlaying) latestActions.togglePlayer()
            videoStartMs = player.position
        } else {
            if (latestActions.playerPlaying) latestActions.togglePlayer()
            previewStartMs = startMs
            val local = Downloads.localFile(previewVid)
            if (local != null) {
                previewRoute = "local"
                preview.setMediaItem(MediaItem.Builder()
                    .setUri(Uri.fromFile(local)).build())
                preview.prepare()
                if (startMs > 0) preview.seekTo(startMs)
                preview.play()
            } else {
                // Bundle187 device-first preview: the server proxy
                // is bot-walled in waves (503) and was the ONLY
                // preview route, so Discover was silent while Play
                // (device-first) worked. Resolve on-device like
                // PlaybackService, headers carried via
                // ProgressiveMediaSource; proxy only if the device
                // resolve fails. Stale resolves are dropped by
                // previewId/covered checks (same as video layer).
                previewRoute = "resolving"
                scope.launch(Dispatchers.IO) {
                    val r = runCatching {
                        OnDeviceResolver.resolveBlocking(
                            ctx, previewVid, Api.quality)
                    }.getOrNull()
                    withContext(Dispatchers.Main) {
                        if (previewId != previewVid ||
                            latestCovered) return@withContext
                        if (r != null) {
                            previewRoute = "direct"
                            val http = DefaultHttpDataSource.Factory()
                                .setDefaultRequestProperties(r.headers)
                                .setConnectTimeoutMs(8_000)
                                .setReadTimeoutMs(15_000)
                            preview.setMediaSource(
                                ProgressiveMediaSource.Factory(http)
                                    .createMediaSource(
                                        MediaItem.fromUri(r.url)))
                            Api.logProof(
                                "discover preview direct vid=$previewVid")
                        } else {
                            previewRoute = "proxy"
                            preview.setMediaItem(MediaItem.Builder()
                                .setUri(Uri.parse(
                                    Api.audioUrl(previewVid))).build())
                            Api.logProof(
                                "discover preview proxy vid=$previewVid")
                        }
                        preview.prepare()
                        if (startMs > 0) preview.seekTo(startMs)
                        preview.play()
                    }
                }
            }
            videoStartMs = startMs
        }
        previewId = previewVid
        // Muted video layer: settled page only (this runs after
        // the 400ms settle debounce), OMV id preferred, cover
        // fallback on any failure. No next-page prefetch.
        videoFor = null; videoResolved = null
        if (discoverVideoAllowed(ctx)) {
            val target = t.omvVideoId?.ifBlank { null } ?: previewVid
            scope.launch(Dispatchers.IO) {
                val r = runCatching {
                    OnDeviceResolver.resolveVideoLowBlocking(ctx, target)
                }.getOrNull()
                withContext(Dispatchers.Main) {
                    if (r != null && previewId == previewVid) {
                        videoResolved = r; videoFor = previewVid
                    }
                }
            }
        }
    }

    // Cover/uncover (bundle 183): covering stops the preview
    // and resumes the paused song; closing the player back
    // onto Discover restarts the settled page's preview
    // after the same settle debounce.
    LaunchedEffect(covered) {
        if (covered) {
            stopPreview(resumePrevious = true)
        } else if (pages.isNotEmpty()) {
            delay(400)
            if (!latestCovered) {
                pages.getOrNull(pagerState.settledPage)
                    ?.let { startPreview(it) }
            }
        }
    }

    Box(Modifier.fillMaxSize().background(Color.Black).testTag("discover_screen")) {
        if (pages.isEmpty()) {
            if (loading) {
                Box(Modifier.fillMaxSize(), Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Eyebrow("FOR YOU")
                        Spacer(Modifier.height(10.dp))
                        Text("Discover", color = Color.White, fontSize = 34.sp,
                            fontWeight = FontWeight.Bold,
                            modifier = Modifier.testTag("discover_title"))
                        Spacer(Modifier.height(20.dp))
                        WavyLoader()
                    }
                }
            } else {
                Box(Modifier.fillMaxSize(), Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(error.ifBlank { "Nothing to discover yet." }, color = Dim)
                        Spacer(Modifier.height(14.dp))
                        PillBtn("Retry", active = true) { load() }
                    }
                }
            }
            return@Box
        }
        VerticalPager(state = pagerState, modifier = Modifier.fillMaxSize()) { page ->
            val t = pages[page]
            // Settled page autoplays its preview (400ms debounce
            // so a fast swipe-through fires none). Per-page effect:
            // screen-level snapshotFlow never emitted in proof.
            val settled = pagerState.settledPage == page
            LaunchedEffect(settled, t.videoId) {
                if (settled) {
                    delay(400)
                    if (pagerState.settledPage == page) {
                        startPreview(t)
                        scope.launch { LyricsCache.load(t) }
                        val vid = t.videoId
                        if (vid != null && vid !in likedFriends) {
                            val bubbles = runCatching {
                                Api.songBubbles(vid)
                            }.getOrDefault(emptyList())
                            likedFriends = likedFriends + (vid to
                                bubbles.filter { it.kind == "like" }
                                    .distinctBy { it.handle })
                        }
                    }
                }
            }
            val isCurrent = t.videoId != null && t.videoId == player.current?.videoId
            val dur = if (isCurrent && player.duration > 0) player.duration
                else (t.durationMs ?: 0L)
            val liked = t.videoId in actions.likedIds
            val matching = notes.filter { it.videoId == t.videoId && !it.isSelf }
                .distinctBy { it.handle.lowercase() }
            var menu by remember(t.videoId) { mutableStateOf(false) }
            var addToPlaylist by remember(t.videoId) { mutableStateOf(false) }
            Box(Modifier.fillMaxSize().testTag("discover_card")) {
                Cover(t.art(1280), Modifier.fillMaxSize(), radius = 0, desc = t.title, border = false)
                if (settled && videoFor != null &&
                    videoFor == t.videoId) {
                    videoResolved?.let { r ->
                        DiscoverVideoLayer(r, videoStartMs)
                    }
                }
                Box(Modifier.fillMaxSize().background(Brush.verticalGradient(
                    colorStops = arrayOf(
                        0f to Color.Black.copy(alpha = 0.55f),
                        0.18f to Color.Black.copy(alpha = 0.12f),
                        0.45f to Color.Transparent,
                        0.62f to Color.Black.copy(alpha = 0.55f),
                        0.78f to Color.Black.copy(alpha = 0.85f),
                        1f to Color.Black.copy(alpha = 0.96f)))))
                // Top bar
                Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 18.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    if (socialRevealed && noteTracks.isNotEmpty()) {
                        Text("Discover",
                            color = if (friendsMode) Dim else Color.White,
                            fontSize = 22.sp, fontWeight = FontWeight.Bold,
                            style = ArtTextStyle,
                            modifier = Modifier.clickable { friendsMode = false })
                        Spacer(Modifier.width(16.dp))
                        Text("Friends",
                            color = if (friendsMode) Color.White else Dim,
                            fontSize = 22.sp, fontWeight = FontWeight.Bold,
                            style = ArtTextStyle,
                            modifier = Modifier.clickable { friendsMode = true })
                        Spacer(Modifier.width(10.dp))
                        Box {
                            notes.filter { !it.isSelf }.distinctBy { it.handle }
                                .take(3).forEachIndexed { i, n ->
                                Cover(n.picture,
                                    Modifier.offset(x = (i * 18).dp).size(28.dp),
                                    radius = 99, desc = n.displayName,
                                    border = false)
                            }
                        }
                    } else {
                        Column {
                            Eyebrow("FOR YOU", Color.White.copy(alpha = 0.85f),
                                overArt = true)
                            Text("Discover", color = Color.White, fontSize = 34.sp,
                                fontWeight = FontWeight.Bold,
                                letterSpacing = (-0.6).sp, style = ArtTextStyle,
                                modifier = Modifier.testTag("discover_title"))
                        }
                    }
                    Spacer(Modifier.weight(1f))
                    val pic = Api.mediaUrl(me.optStr("picture").ifBlank { null })
                    if (pic != null) {
                        Cover(pic, Modifier.size(36.dp)
                            .clickable { actions.openDest(Dest.Settings) }
                            .testTag("discover_avatar"),
                            radius = 99, border = false)
                    } else {
                        Box(Modifier.size(36.dp).clip(CircleShape)
                            .background(Highlight)
                            .clickable { actions.openDest(Dest.Settings) }
                            .testTag("discover_avatar"), Alignment.Center) {
                            Text(me.optStr("display_name")
                                .ifBlank { me.optStr("username") }
                                .take(1).uppercase().ifBlank { "T" },
                                color = Color.White, fontWeight = FontWeight.Bold)
                        }
                    }
                }
                // Right rail: bottom-anchored thumb zone (IG position),
                // More just above the progress/friends row, dock-padded container, 16dp baseline.
                Column(
                    Modifier.align(Alignment.BottomEnd)
                        .padding(end = 16.dp, bottom = 16.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        val resolving = resolvingId != null &&
                            resolvingId == t.videoId
                        val playingThis = isCurrent && player.playing
                        DiscoverPlayButton(playingThis,
                            "discover_play") {
                            // iPhone playFromStart: current song
                            // toggles pause/resume; any other song
                            // resolves visibly, then plays from
                            // 0:00 (never the hook).
                            val vid = t.videoId
                            // Explicit play owns playback: preview
                            // stops, paused song is not resumed.
                            stopPreview(resumePrevious = false)
                            when {
                                isCurrent -> actions.togglePlayer()
                                vid.isNullOrBlank() ->
                                    actions.toast(
                                        "This song cannot play yet.")
                                !resolving -> {
                                    resolvingId = vid
                                    scope.launch {
                                        val ok = Api.prepareAwait(vid)
                                        Api.logProof(
                                            "discover play resolve id=$vid ok=$ok")
                                        resolvingId = null
                                        actions.playQueue(pages, page)
                                        if (!ok) actions.toast(
                                            "Still loading ${t.title}\u2026")
                                    }
                                }
                            }
                        }
                        Spacer(Modifier.height(3.dp))
                        Text(when {
                            resolving -> "Loading\u2026"
                            playingThis -> "Pause"
                            else -> "Play"
                        },
                            color = Color.White, fontSize = 11.sp,
                            fontWeight = FontWeight.Medium, style = ArtTextStyle,
                            modifier = Modifier.testTag("discover_play_label"))
                    }
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        DiscoverRailIcon(
                            if (liked) KubaiIcons.HeartFilled else KubaiIcons.Heart,
                            "Like", tag = "discover_like") {
                            actions.toggleLike(t)
                        }
                        Spacer(Modifier.height(3.dp))
                        Text("Like", color = Color.White, fontSize = 11.sp,
                            fontWeight = FontWeight.Medium, style = ArtTextStyle)
                    }
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    DiscoverRailIcon(KubaiIcons.Share, "Share",
                            tag = "discover_share") {
                            shareTrack = t
                        }
                        Spacer(Modifier.height(3.dp))
                        Text("Share", color = Color.White, fontSize = 11.sp,
                            fontWeight = FontWeight.Medium, style = ArtTextStyle)
                    }
                    Box {
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            DiscoverRailIcon(KubaiIcons.MoreHorizontal, "More",
                                tag = "discover_more") { menu = true }
                            Spacer(Modifier.height(3.dp))
                            Text("More", color = Color.White, fontSize = 11.sp,
                                fontWeight = FontWeight.Medium, style = ArtTextStyle)
                        }
                        DropdownMenu(expanded = menu, onDismissRequest = { menu = false },
                            containerColor = ThemisAppearance.menuFill(CardRaised),
                            shape = RoundedCornerShape(16.dp)) {
                            // Bundle187: single Share row first.
                            DropdownMenuItem(text = { Text("Share", color = Color.White) },
                                onClick = { menu = false; shareTrack = t })
                            DropdownMenuItem(text = { Text("Play next", color = Color.White) },
                                onClick = { menu = false; actions.playNext(t) })
                            DropdownMenuItem(text = { Text("Add to queue", color = Color.White) },
                                onClick = { menu = false; actions.addToQueue(t) })
                            DropdownMenuItem(text = { Text("Add to playlist", color = Color.White) },
                                onClick = { menu = false; addToPlaylist = true })
                            run {
                                val downloadRecords by
                                    Downloads.records.collectAsState()
                                DownloadMenuItem(
                                    t,
                                    downloadRecords.firstOrNull {
                                        it.key == t.videoId
                                    },
                                    actions) { menu = false }
                            }
                            DropdownMenuItem(text = { Text("Go to artist", color = Color.White) },
                                onClick = { menu = false; actions.openArtist(t.displayArtist) })
                            DropdownMenuItem(text = { Text("Don't recommend", color = Color.White) },
                                onClick = {
                                    menu = false
                                    scope.launch {
                                        runCatching {
                                            Api.post("events", JSONObject()
                                                .put("video_id", t.videoId)
                                                .put("kind", "dont_recommend"))
                                        }
                                    }
                                    actions.toast("Won't recommend this")
                                })
                        }
                    }
                }
                if (addToPlaylist) AddToPlaylistSheet(t, actions) { addToPlaylist = false }
                // Bottom block above the docked tab bar
                Column(Modifier.align(Alignment.BottomStart).fillMaxWidth()
                    .padding(start = 16.dp, end = 76.dp).padding(bottom = 8.dp)) {
                    // Friend bubbles on this song
                    matching.take(2).forEach { n ->
                        Row(Modifier.padding(bottom = 10.dp),
                            verticalAlignment = Alignment.CenterVertically) {
                            Box {
                                Cover(n.picture, Modifier.size(38.dp), radius = 99,
                                    desc = n.displayName, border = false)
                                Icon(KubaiIcons.HeartFilled, null,
                                    tint = Color.White,
                                    modifier = Modifier
                                        .align(Alignment.BottomEnd)
                                        .size(14.dp))
                            }
                            Spacer(Modifier.width(10.dp))
                            Box(Modifier.clickable {
                                    // Friend note bubble: tap plays
                                    // their shared song.
                                    if (n.videoId.isNotBlank())
                                        actions.playQueue(listOf(Track(
                                            id = n.videoId,
                                            videoId = n.videoId,
                                            title = n.title,
                                            artist = n.artist,
                                            thumbnail = n.thumbnail)), 0)
                                }
                                .padding(vertical = 8.dp)
                                .testTag("discover_note_${n.handle}")) {
                                Text(n.bubble, color = Color.White, fontSize = 13.sp,
                                    fontWeight = FontWeight.Medium, maxLines = 1,
                                    style = ArtTextStyle,
                                    overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                    t.videoId?.let { trendingRanks[it] }?.let { rank ->
                        Row(Modifier.padding(bottom = 10.dp)
                            .testTag("discover_trending_badge"),
                            verticalAlignment = Alignment.CenterVertically) {
                            Icon(KubaiIcons.TrendingUp, null,
                                tint = Color.White,
                                modifier = Modifier.size(14.dp))
                            Spacer(Modifier.width(5.dp))
                            Text("Trending now #$rank",
                                color = Color.White, fontSize = 12.sp,
                                fontWeight = FontWeight.Bold,
                                style = ArtTextStyle, maxLines = 1)
                        }
                    }
                    Row(Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically) {
                        Cover(t.art(240), Modifier.size(36.dp), radius = 99,
                            desc = t.displayArtist, border = false)
                        Spacer(Modifier.width(10.dp))
                        Box(Modifier.weight(1f, fill = false)
                            .clickable { actions.openArtist(t.displayArtist) }
                            .padding(vertical = 6.dp)
                            .testTag("discover_artist")) {
                            Text(t.displayArtist, color = Color.White, fontSize = 16.sp,
                                lineHeight = 20.sp,
                                fontWeight = FontWeight.Bold, maxLines = 1,
                                style = ArtTextStyle,
                                overflow = TextOverflow.Ellipsis)
                        }
                        Spacer(Modifier.width(12.dp))
                        val isFollowing = t.displayArtist in followingArtists
                        Text(if (isFollowing) "Following" else "Follow",
                            color = Color.White, fontSize = 15.sp,
                            fontWeight = FontWeight.Bold,
                            style = ArtTextStyle, maxLines = 1,
                            modifier = Modifier
                                .clickable {
                            followingArtists = if (isFollowing)
                                followingArtists - t.displayArtist else followingArtists + t.displayArtist
                            scope.launch {
                                runCatching { Api.toggleFollow(t.displayArtist) }
                                    .onSuccess { now ->
                                        followingArtists = if (now)
                                            followingArtists + t.displayArtist
                                        else followingArtists - t.displayArtist
                                    }
                                    .onFailure {
                                        followingArtists = if (isFollowing)
                                            followingArtists + t.displayArtist
                                        else followingArtists - t.displayArtist
                                    }
                            }
                                }
                                .padding(horizontal = 8.dp, vertical = 8.dp)
                                .testTag("discover_follow"))
                    }
                    Spacer(Modifier.height(10.dp))
                    Text(t.title, color = Color.White, fontSize = 28.sp,
                        lineHeight = 32.sp, fontWeight = FontWeight.Bold,
                        letterSpacing = (-0.4).sp, maxLines = 2,
                        style = ArtTextStyle,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(end = 16.dp)
                            .testTag("discover_song_title"))
                    if (previewId != null && previewId == t.videoId) {
                        Spacer(Modifier.height(6.dp))
                        Text("Previewing", color = Color.White,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Bold,
                            style = ArtTextStyle,
                            modifier = Modifier
                                .testTag("discover_previewing"))
                    }
                    Spacer(Modifier.height(6.dp))
                    Box(Modifier.padding(end = 16.dp)) {
                        Text(honestReason(t, actions.ownArtists),
                            color = Color.White.copy(alpha = 0.92f), fontSize = 14.sp,
                            fontWeight = FontWeight.Medium, maxLines = 1,
                            style = ArtTextStyle,
                            overflow = TextOverflow.Ellipsis)
                    }
                    Spacer(Modifier.height(14.dp))
                    val friendsLiked = t.videoId?.let { likedFriends[it] }.orEmpty()
                    if (friendsLiked.isNotEmpty()) {
                        Spacer(Modifier.height(12.dp))
                        Row(verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier.testTag("discover_friends_liked")) {
                            Box {
                                friendsLiked.take(3).forEachIndexed { i, f ->
                                    if (f.picture != null) {
                                        Cover(f.picture,
                                            Modifier.offset(x = (i * 18).dp).size(26.dp),
                                            radius = 99, desc = f.displayName,
                                            border = false)
                                    } else {
                                        Box(Modifier.offset(x = (i * 18).dp).size(26.dp)
                                            .clip(CircleShape)
                                            .background(Highlight),
                                            Alignment.Center) {
                                            Text(f.displayName.take(1).uppercase(),
                                                color = Color.White, fontSize = 11.sp,
                                                fontWeight = FontWeight.Bold)
                                        }
                                    }
                                }
                            }
                            Spacer(Modifier.width((18 * minOf(friendsLiked.size, 3) + 2).dp))
                            Text("Your friends also liked this",
                                color = Color.White.copy(alpha = 0.9f),
                                fontSize = 13.sp, fontWeight = FontWeight.Medium,
                                maxLines = 1, style = ArtTextStyle)
                        }
                    }
                }
            }
        }
    }
    shareTrack?.let { t ->
        ShareSheet(t, actions, startAtPoster = true) { shareTrack = null }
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
    var people by remember { mutableStateOf<List<SocialPerson>>(emptyList()) }
    var genres by remember { mutableStateOf<List<Pair<String, String?>>>(emptyList()) }
    var searching by remember { mutableStateOf(false) }
    var searched by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    val searchCtx = androidx.compose.ui.platform.LocalContext.current
    // Keyboard root cause: nothing ever dismissed it -- not scroll,
    // not search submit, not tapping a result -- so it sat over the
    // results and scrolling felt broken (drag under the keyboard).
    // Dismiss on scroll-drag and on submit; imePadding keeps the
    // list's tail reachable above the keyboard while it is up.
    val keyboard = LocalSoftwareKeyboardController.current
    val focusManager = LocalFocusManager.current
    val listState = rememberLazyListState()
    LaunchedEffect(listState) {
        // Hide only once scrolling has actually started (0.4.9).
        // The old pointer observer hid the keyboard + cleared
        // focus at touch-slop, mid-gesture: the IME resize landed
        // while the finger was still deciding scroll vs swipe and
        // the first drag read as stuck. No clearFocus here --
        // focus churn recomposes the field during the scroll;
        // runSearch still clears it on submit.
        snapshotFlow { listState.isScrollInProgress }.collect { scrolling ->
            if (scrolling) keyboard?.hide()
        }
    }

    var searchSeq by remember { mutableIntStateOf(0) }
    fun runSearch(q: String) {
        if (q.isBlank()) return
        // Bundle186: stale slower search must not overwrite newer
        // results (generic artist rows replacing exact match).
        val seq = ++searchSeq
        keyboard?.hide(); focusManager.clearFocus()
        searching = true; searched = true; error = ""; suggestions = emptyList()
        scope.launch { people = runCatching { Api.searchPeople(q) }.getOrDefault(emptyList()) }
        scope.launch {
            runCatching { Api.search(q) }
                .onSuccess { o ->
                    if (seq != searchSeq) return@onSuccess
                    results = Parity198.filterHidden(
                        o.optJSONArray("results").tracks())
                    similar = Parity198.filterHidden(
                        o.optJSONArray("similar").tracks())
                    artistTracks = Parity198.filterHidden(
                        o.optJSONArray("artist_tracks").tracks())
                    versions = Parity198.filterHidden(
                        o.optJSONArray("versions").tracks())
                    // Bundle198 fuzzy: thin exact results get
                    // typo-tolerant extras (search/fuzzy +
                    // local fuzzy rank), appended deduped.
                    if (results.size < 3) scope.launch {
                        val extra = Parity198.filterHidden(
                            fuzzyRank(q, fuzzySearch(q)))
                            .filter { f -> results.none {
                                it.videoId == f.videoId } }
                        if (seq == searchSeq && extra.isNotEmpty())
                            results = results + extra
                    }
                    ColdCache.saveSearch(searchCtx, q, results)
                    val seed = o.optJSONObject("seed")
                    seedArtist = if (o.optBoolean("artist_match") && seed != null)
                        cleanArtistName(seed.optStr("artist")).ifBlank { null }
                    else null
                }
                .onFailure {
                    if (seq == searchSeq)
                        error = (it as? ApiException)?.message ?: "Search failed."
                }
            if (seq == searchSeq) searching = false
        }
    }

    LaunchedEffect(Unit) {
        runCatching {
            val g = Api.get("genres").optJSONArray("items")
            val gl = mutableListOf<Pair<String, String?>>()
            if (g != null) for (i in 0 until g.length()) {
                val o = g.optJSONObject(i) ?: continue
                val name = o.optStr("genre")
                if (name.isNotBlank()) gl += name to
                    Api.mediaUrl(o.optStr("cover").ifBlank { null })
            }
            genres = gl
        }
    }
    LaunchedEffect(query) {
        if (query.length < 2) { suggestions = emptyList(); return@LaunchedEffect }
        delay(180)
        runCatching { Api.suggest(query) }.onSuccess { suggestions = it }
    }

    // Full-width scroll surface: the list spans edge to edge and
    // every row inside it is fillMaxWidth, so a drag starting on
    // either margin scrolls exactly like one on a song row.
    LazyColumn(state = listState,
        modifier = Modifier.fillMaxSize().imePadding()
            .testTag("search_list")) {
        item { ScreenTitle("Search") }
        item {
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 16.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .themisSurface(RoundedCornerShape(12.dp), Card,
                        alpha = 0.62f, lighten = 0.22f)
                    .padding(start = 18.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Icon(KubaiIcons.Search, null, tint = Dim,
                    modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(10.dp))
                Box(Modifier.weight(1f)) {
                    if (query.isEmpty()) Text("Songs, artists…", color = Dim,
                        fontSize = 16.sp)
                    BasicTextField(
                        query, { query = it },
                        modifier = Modifier.fillMaxWidth().testTag("search_field"),
                        singleLine = true,
                        textStyle = TextStyle(color = Color.White, fontSize = 16.sp,
                            fontFamily = Figtree),
                        cursorBrush = SolidColor(Color.White),
                        keyboardOptions = KeyboardOptions(
                            imeAction = androidx.compose.ui.text.input.ImeAction.Search),
                        keyboardActions = androidx.compose.foundation.text.KeyboardActions(
                            onSearch = { runSearch(query.trim()) }),
                    )
                }
                if (query.isNotEmpty()) {
                    IconButton(onClick = { query = "" },
                        Modifier.size(44.dp).testTag("search_clear")) {
                        Icon(KubaiIcons.X, "Clear", tint = Color.White,
                            modifier = Modifier.size(22.dp))
                    }
                }
            }
            Spacer(Modifier.height(14.dp))
        }
        if (!searched && query.isBlank()) {
            val browseGenres = genres.ifEmpty {
                listOf("Afrobeats", "R&B", "Hip-Hop", "Pop", "Alte", "Amapiano",
                    "Dancehall", "Gospel").map { it to null }
            }
            item { SectionHeader("Browse genres") }
            items(browseGenres.chunked(2)) { pair ->
                Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    for ((name, cover) in pair) {
                        Box(Modifier.weight(1f).aspectRatio(1.6f)
                            .clip(RoundedCornerShape(12.dp)).background(Card)
                            .clickable { actions.openDest(Dest.Genre(name)) }) {
                            Cover(cover, Modifier.fillMaxSize(), radius = 12, desc = name,
                                trimBars = true)
                            Box(Modifier.fillMaxSize().background(Brush.verticalGradient(
                                listOf(Color.Transparent,
                                    Color.Black.copy(alpha = 0.65f)))))
                            Text(name.replaceFirstChar { it.uppercase() }, color = Color.White, fontWeight = FontWeight.Bold,
                                fontSize = 17.sp, maxLines = 1,
                                modifier = Modifier.align(Alignment.BottomStart)
                                    .padding(14.dp))
                        }
                    }
                    if (pair.size == 1) Spacer(Modifier.weight(1f))
                }
            }
        }
        if (searching) item { LoadingOrError(true, "") {} }
        if (error.isNotBlank()) item { LoadingOrError(false, error) { runSearch(query.trim()) } }
        if (!searched && suggestions.isNotEmpty()) {
            items(suggestions) { s ->
                Row(
                    Modifier.fillMaxWidth().clickable { query = s; runSearch(s) }
                        .padding(horizontal = 16.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(KubaiIcons.SearchBold, null, tint = Dim, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(12.dp))
                    Text(s, color = Color.White)
                }
            }
        }
        if (people.isNotEmpty()) {
            item { SectionHeader("People") }
            items(people) { person ->
                Row(Modifier.fillMaxWidth()
                    .clickable { actions.openDest(Dest.UserProfile(person.handle)) }
                    .padding(horizontal = 16.dp, vertical = 10.dp)
                    .testTag("people_${person.handle}"),
                    verticalAlignment = Alignment.CenterVertically) {
                    Cover(person.picture, Modifier.size(52.dp), radius = 99, desc = person.name)
                    Spacer(Modifier.width(14.dp))
                    Column(Modifier.weight(1f)) {
                        Text(person.name, color = Color.White, fontSize = 16.sp,
                            fontWeight = FontWeight.Medium, maxLines = 1,
                            overflow = TextOverflow.Ellipsis)
                        Text("@${person.handle}", color = Dim, fontSize = 13.sp, maxLines = 1)
                    }
                }
            }
        }
        seedArtist?.let { artist ->
            item {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)
                        .clip(RoundedCornerShape(12.dp)).background(Card)
                        .clickable { actions.openArtist(artist) }.padding(16.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Cover(results.firstOrNull()?.art(240), Modifier.size(64.dp), radius = 99, desc = artist)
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
                    modifier = Modifier.fillMaxWidth().padding(24.dp))
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

@Composable
fun SectionHeader(text: String, icon: ImageVector? = null) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) {
            Icon(icon, null, tint = Color.White, modifier = Modifier.size(20.dp))
            Spacer(Modifier.width(8.dp))
        }
        Text(text, color = Color.White, fontSize = 22.sp, lineHeight = 26.sp,
            fontWeight = FontWeight.Bold, letterSpacing = (-0.3).sp)
    }
}

// ---------------------------------------------------------------- library

/** One album/EP/single for the Library Albums chip, separate
 *  from Playlists, never mixed into it. Two real sources only
 *  (bundle185, Excel Dec 26 "No albums yet" with liked songs
 *  present): albums the server saved (GET library "albums", when
 *  it sends them) and albums grouped from liked tracks that
 *  carry album metadata (iOS AlbumSummary.group parity). Home
 *  album shelves are catalogue, never a Library source, and no
 *  album is invented from a track with no album field.
 *  Type by the server rule: 1-2 tracks Single, 3-6 EP, 7+
 *  Album, unless the server named the type itself. */
data class LibraryAlbum(
    val name: String, val artist: String,
    val cover: String?, val tracks: List<Track>,
    // Server-sent totals for a saved album whose tracks were not
    // sent with it; null for a liked-derived album, whose track
    // list is only the liked subset, never the album total.
    val savedCount: Int? = null,
    val savedType: String? = null,
) {
    val type: String get() = savedType ?: when {
        (savedCount ?: tracks.size) >= 7 -> "Album"
        (savedCount ?: tracks.size) >= 3 -> "EP"
        else -> "Single"
    }
    val key: String
        get() = name.trim().lowercase() + "|" +
            artist.trim().lowercase()
}

/** Group liked tracks by album + artist (name alone merged two
 *  artists' same-named albums; case variants split one album).
 *  Tracks with no album metadata cannot be grouped and are
 *  skipped -- that is the honest empty case the Albums tab now
 *  names instead of claiming no albums exist. */
fun libraryAlbums(tracks: List<Track>): List<LibraryAlbum> {
    val byAlbum = LinkedHashMap<String, MutableList<Track>>()
    for (t in tracks) {
        val album = t.album?.trim().orEmpty()
        if (album.isNotEmpty()) {
            val key = album.lowercase() + "|" +
                t.displayArtist.lowercase()
            byAlbum.getOrPut(key) { mutableListOf() } += t
        }
    }
    return byAlbum.values.map { list ->
        LibraryAlbum(list.first().album!!.trim(),
            list.first().displayArtist,
            list.first().art(320), list)
    }
}

/** Saved albums from GET library, when the server sends an
 *  "albums" array. Before bundle185 this array was never read:
 *  the parser took liked/playlists/shared/follows only, so a
 *  server-saved album could not appear here at all. Field names
 *  follow the payload conventions already used elsewhere
 *  (name/title, artist, cover/thumbnail, items/tracks, count). */
fun savedLibraryAlbums(arr: JSONArray?): List<LibraryAlbum> {
    if (arr == null) return emptyList()
    val out = ArrayList<LibraryAlbum>(arr.length())
    for (i in 0 until arr.length()) {
        val o = arr.optJSONObject(i) ?: continue
        val name = o.optStr("name")
            .ifBlank { o.optStr("title") }
            .ifBlank { o.optStr("album") }.trim()
        if (name.isEmpty()) continue
        val artist = cleanArtistName(o.optStr("artist")
            .ifBlank { o.optStr("artist_name") })
        val tracks = (o.optJSONArray("items")
            ?: o.optJSONArray("tracks")).tracks()
        val count = listOf("count", "track_count", "song_count")
            .firstNotNullOfOrNull { k ->
                o.optInt(k).takeIf { o.has(k) && it > 0 }
            }
        val type = o.optStr("type").trim().lowercase()
            .takeIf { it in setOf("album", "ep", "single") }
            ?.replaceFirstChar { it.uppercase() }
            ?.replace("Ep", "EP")
        out += LibraryAlbum(
            name = name, artist = artist,
            cover = Api.mediaUrl(o.optStr("cover")
                .ifBlank { o.optStr("thumbnail_hd") }
                .ifBlank { o.optStr("thumbnail") }
                .ifBlank { o.optStr("image") }
                .ifBlank { null })
                ?: tracks.firstOrNull()?.art(320),
            tracks = tracks,
            savedCount = count ?: tracks.size.takeIf { it > 0 },
            savedType = type,
        )
    }
    return out.distinctBy { it.key }
}

/** Saved albums first; a liked-derived album matching a saved
 *  one fills in its tracks/cover instead of duplicating the
 *  card, unmatched derived albums follow in liked order. */
fun mergeLibraryAlbums(saved: List<LibraryAlbum>,
                       derived: List<LibraryAlbum>):
        List<LibraryAlbum> {
    if (saved.isEmpty()) return derived
    val derivedByKey = derived.associateBy { it.key }
    val merged = saved.map { album ->
        val match = derivedByKey[album.key]
        when {
            match == null -> album
            album.tracks.isEmpty() -> album.copy(
                tracks = match.tracks,
                cover = album.cover ?: match.cover)
            album.cover == null -> album.copy(cover = match.cover)
            else -> album
        }
    }
    val savedKeys = saved.map { it.key }.toSet()
    return merged + derived.filter { it.key !in savedKeys }
}

/** Library tab segment (bundle183): one of four equal-weight
 *  segments in the stacked toggle row -- 36 high, radius 8,
 *  #242424 idle, white fill / black text selected, no outline.
 *  Caller supplies Modifier.weight(1f) so all four tabs are
 *  always visible in the one fixed row (no scroll). */
@Composable
fun LibraryChip(label: String, selected: Boolean, tag: String,
                modifier: Modifier = Modifier,
                onClick: () -> Unit) {
    Box(
        modifier.buttonSemantics(label, selected = selected)
            .clickable { onClick() }.testTag(tag),
        Alignment.Center,
    ) {
        Box(
            Modifier.fillMaxWidth().height(36.dp)
                .clip(RoundedCornerShape(8.dp))
                .then(if (selected) Modifier.background(Color.White)
                    else Modifier.themisSurface(
                        RoundedCornerShape(8.dp), CardRaised,
                        alpha = 0.66f, lighten = 0.18f))
                .padding(horizontal = 4.dp),
            Alignment.Center,
        ) {
            Text(label, fontSize = 13.sp,
                fontWeight = FontWeight.Medium, maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                color = if (selected) Color.Black else Color.White)
        }
    }
}

/** Library list row (0.5.25 token): margin 16, cover 56, pitch 74. */
@Composable
fun LibraryListRow(
    title: String, sub: String, tag: String? = null,
    onOpen: () -> Unit, cover: @Composable () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().height(64.dp).clickable { onOpen() } // bundle182 row64
            .padding(horizontal = 16.dp)
            .then(if (tag != null) Modifier.testTag(tag) else Modifier),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        cover()
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = Color.White,
                style = MaterialTheme.typography.titleMedium
                    .copy(fontSize = 16.sp, lineHeight = 20.sp),
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(sub, color = Dim,
                style = MaterialTheme.typography.bodyMedium,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}


@Composable
fun LibraryScreen(actions: Actions) {
    var likedCount by remember { mutableIntStateOf(0) }
    var playlists by remember { mutableStateOf<List<PlaylistSummary>>(emptyList()) }
    var shared by remember { mutableStateOf<List<PlaylistSummary>>(emptyList()) }
    var smartLists by remember { mutableStateOf<List<SmartSummary>>(emptyList()) }
    var playingKey by remember { mutableStateOf<String?>(null) }
    var follows by remember { mutableStateOf<List<Pair<String, String>>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    var showCreate by remember { mutableStateOf(false) }
    var newName by remember { mutableStateOf("") }
    // Bundle183 Library: Playlists / Albums / Liked / Artists in
    // one stacked toggle row, one + menu, list/grid toggle
    // persisted across launches.
    val ctx = LocalContext.current
    var section by remember { mutableStateOf("playlists") }
    var grid by remember { mutableStateOf(
        ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
            .getBoolean("library_grid", false)) }
    // Albums = server-saved (GET library) merged with albums
    // grouped from liked tracks; neither source alone is the
    // whole tab (bundle185).
    var savedAlbums by remember {
        mutableStateOf<List<LibraryAlbum>>(emptyList()) }
    var derivedAlbums by remember {
        mutableStateOf<List<LibraryAlbum>>(emptyList()) }
    // Liked tab tracks, newest first (Api.likedTracks reverses).
    var likedTracks by remember { mutableStateOf<List<Track>>(emptyList()) }
    // The liked fetch lands after `loading` clears, so the empty
    // state waits for it instead of flashing "nothing liked".
    var likedLoaded by remember { mutableStateOf(false) }
    // Liked fetch failed: Albums/Liked say so with a retry
    // instead of a false "nothing here" (bundle185).
    var likedError by remember { mutableStateOf(false) }
    var showPlusMenu by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    fun load() {
        loading = true; error = ""
        likedLoaded = false; likedError = false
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
                        val n = cleanArtistName(fo.optStr("name"))
                        if (n.isNotBlank()) fl += n to fo.optStr("image")
                    } else {
                        val n = cleanArtistName(f.optStr(i))
                        if (n.isNotBlank()) fl += n to ""
                    }
                }
                follows = fl
                savedAlbums = savedLibraryAlbums(
                    o.optJSONArray("albums"))
            }.onFailure { error = (it as? ApiException)?.message ?: "Could not load your library." }
            loading = false
            // Smart mixes are additive: a failure hides the cards,
            // never the library (same rule as Home charts).
            runCatching { Api.get("smart").optJSONArray("lists").smartLists() }
                .onSuccess { smartLists = it }
            // Albums + Liked tabs share this one liked-tracks fetch
            // (albums grouped from it, iOS parity). Additive too: a
            // failure empties those tabs, never Library.
            runCatching { Api.likedTracks() }
                .onSuccess {
                    likedTracks = it
                    likedCount = it.size
                    derivedAlbums = libraryAlbums(it)
                    likedLoaded = true
                }
                .onFailure {
                    likedLoaded = true; likedError = true
                }
        }
    }
    LaunchedEffect(Unit) { load() }

    // Card play buttons: fetch the tracks, then play the queue.
    fun playPlaylist(p: PlaylistSummary) {
        if (playingKey != null) return
        playingKey = "playlist:${p.id}"
        scope.launch {
            runCatching { Api.get("playlists/${p.id}").optJSONArray("items").tracks() }
                .onSuccess {
                    if (it.isEmpty()) actions.toast("${p.name} has no songs yet")
                    else actions.playQueue(it, 0)
                }
                .onFailure { actions.toast("Could not play ${p.name}") }
            playingKey = null
        }
    }
    fun playSmart(smart: SmartSummary) {
        if (playingKey != null) return
        playingKey = "smart:${smart.key}"
        scope.launch {
            runCatching { Api.get("smart/${smart.key}").optJSONArray("items").tracks() }
                .onSuccess { raw ->
                    // Liked card play starts at the newest like,
                    // matching the Liked Songs page (0.5.15).
                    val it = if (smart.key == "liked") raw.reversed() else raw
                    if (it.isEmpty()) actions.toast("${smart.name} has no songs yet")
                    else actions.playQueue(it, 0)
                }
                .onFailure { actions.toast("Could not play ${smart.name}") }
            playingKey = null
        }
    }

    if (showCreate) {
        AlertDialog(containerColor = ThemisAppearance.sheetFill(CardRaised), shape = RoundedCornerShape(20.dp), titleContentColor = Color.White, textContentColor = Dim,
            onDismissRequest = { showCreate = false },
            title = { Text("New playlist") },
            text = {
                ThemisOutlinedTextField(newName, { newName = it }, label = { Text("Name") }, singleLine = true)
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

    val downloadRecords by Downloads.records.collectAsState()
    val doneCount = downloadRecords.count {
        it.status == DownloadStatus.DONE
    }
    val activeCount = downloadRecords.count {
        it.status == DownloadStatus.QUEUED ||
            it.status == DownloadStatus.DOWNLOADING
    }
    val downloadsSub = when {
        activeCount > 0 ->
            "$doneCount downloaded \u00b7 $activeCount in queue \u00b7 ${fmtBytes(Downloads.storageBytes())}"
        doneCount > 0 ->
            "$doneCount songs \u00b7 ${fmtBytes(Downloads.storageBytes())} \u00b7 plays offline"
        downloadRecords.isNotEmpty() ->
            "${downloadRecords.size} paused or failed"
        else -> "Songs saved on this phone"
    }
    val albums = mergeLibraryAlbums(savedAlbums, derivedAlbums)
    fun albumSub(album: LibraryAlbum): String {
        val parts = mutableListOf(album.type)
        if (album.artist.isNotBlank()) parts += album.artist
        // A derived album's tracks are the liked subset only;
        // never present that count as the album total.
        when {
            album.savedCount != null ->
                parts += "${album.savedCount} songs"
            album.tracks.isNotEmpty() ->
                parts += "${album.tracks.size} liked"
        }
        return parts.joinToString(" \u00b7 ")
    }
    fun openAlbum(album: LibraryAlbum) {
        when {
            album.tracks.isNotEmpty() -> actions.openDest(
                Dest.TrackList(album.name, album.tracks,
                    searchable = true))
            album.artist.isNotBlank() ->
                actions.openArtist(album.artist)
            else -> actions.toast(
                "No songs saved from ${album.name} yet")
        }
    }
    LazyColumn(Modifier.fillMaxSize()) {
        item {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) { ScreenTitle("Library") }
                // List/grid toggle, persisted. Kubai List is the only
                // layout glyph in the set, so the label carries it.
                Row(
                    Modifier.clip(RoundedCornerShape(8.dp))
                        .glassOnlySurface(RoundedCornerShape(8.dp))
                        .clickable {
                            grid = !grid
                            ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
                                .edit().putBoolean("library_grid", grid).apply()
                        }
                        .heightIn(min = 48.dp)
                        .padding(horizontal = 8.dp, vertical = 8.dp)
                        .testTag("library_layout_toggle"),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(KubaiIcons.List, null, tint = Dim,
                        modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(5.dp))
                    Text(if (grid) "Grid" else "List", color = Dim,
                        fontSize = 13.sp, fontWeight = FontWeight.Medium)
                }
                // One + menu (0.5.25): create / import / join live
                // here, no action pills or banner above the chips.
                Box(Modifier.padding(end = 8.dp)) {
                    IconButton(onClick = { showPlusMenu = true },
                        Modifier.testTag("library_plus")) {
                        Icon(KubaiIcons.Plus, "Add to library",
                            tint = Color.White,
                            modifier = Modifier.size(24.dp))
                    }
                    DropdownMenu(expanded = showPlusMenu,
                        onDismissRequest = { showPlusMenu = false },
                        containerColor = ThemisAppearance.menuFill(CardRaised),
                        shape = RoundedCornerShape(16.dp)) {
                        DropdownMenuItem(
                            text = { Text("New playlist", color = Color.White) },
                            onClick = { showPlusMenu = false; showCreate = true })
                        DropdownMenuItem(
                            text = { Text("Import playlist", color = Color.White) },
                            onClick = {
                                showPlusMenu = false
                                actions.openDest(Dest.Import)
                            })
                        DropdownMenuItem(
                            text = { Text("Import from phone", color = Color.White) },
                            onClick = {
                                showPlusMenu = false
                                actions.openDest(Dest.Import)
                            })
                        DropdownMenuItem(
                            text = { Text("Join a playlist", color = Color.White) },
                            onClick = {
                                showPlusMenu = false
                                actions.openDest(Dest.Collab())
                            })
                    }
                }
            }
        }
        item {
            // Bundle183: all four tabs in one fixed stacked toggle
            // row (#1a1a1a container r10, equal-weight segments),
            // matching iOS -- nothing scrolls off-screen.
            Row(
                Modifier.fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 8.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .themisSurface(RoundedCornerShape(10.dp), Card,
                        alpha = 0.66f, lighten = 0.20f)
                    .padding(4.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                LibraryChip("Playlists", section == "playlists",
                    "library_chip_playlists",
                    Modifier.weight(1f)) { section = "playlists" }
                LibraryChip("Albums", section == "albums",
                    "library_chip_albums",
                    Modifier.weight(1f)) { section = "albums" }
                LibraryChip("Liked", section == "liked",
                    "library_chip_liked",
                    Modifier.weight(1f)) { section = "liked" }
                LibraryChip("Artists", section == "artists",
                    "library_chip_artists",
                    Modifier.weight(1f)) { section = "artists" }
            }
        }
        item { LoadingOrError(loading, error) { load() } }
        if (section == "playlists") {
            // Playlists only: downloads, smart mixes and own/shared
            // playlists. Albums, liked and artists have their own
            // tabs and never mix in here (bundle183: the Liked tab
            // replaced the Liked Songs row/card that lived here).
            if (!grid) {
                item {
                    LibraryListRow("Downloads", downloadsSub,
                        tag = "library_downloads",
                        onOpen = { actions.openDest(Dest.Downloads) }) {
                        Box(Modifier.size(48.dp)
                            .clip(RoundedCornerShape(8.dp))
                            .background(Highlight), Alignment.Center) {
                            Icon(KubaiIcons.Download, null,
                                tint = Color.White,
                                modifier = Modifier.size(24.dp))
                        }
                    }
                }
                items(smartLists) { smart ->
                    LibraryListRow(smart.name,
                        smart.sub ?: "${smart.count} songs",
                        tag = "smart_card_${smart.key}",
                        onOpen = { actions.openDest(
                            Dest.Smart(smart.key, smart.name)) }) {
                        PlaylistCover(
                            seed = "smart:${smart.key}:${smart.name}",
                            name = smart.name,
                            modifier = Modifier.size(48.dp), radius = 8,
                            artUrls = listOf(smart.cover))
                    }
                }
                items(playlists + shared) { p ->
                    LibraryListRow(p.name,
                        "${p.count} songs" +
                            if (p.collab) " \u00b7 shared" else "",
                        tag = "playlist_card_${p.id}",
                        onOpen = { actions.openDest(
                            Dest.Playlist(p.id, p.name)) }) {
                        PlaylistCover(
                            seed = "playlist:${p.id}:${p.name}",
                            name = p.name,
                            modifier = Modifier.size(48.dp), radius = 8,
                            customCover = p.cover, preset = p.preset)
                    }
                }
            } else {
                item {
                    Row(Modifier.fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 6.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Column(Modifier.weight(1f)
                            .clickable { actions.openDest(Dest.Downloads) }
                            .testTag("library_downloads")) {
                            Box(Modifier.fillMaxWidth().aspectRatio(1f)
                                .clip(RoundedCornerShape(16.dp))
                                .background(Highlight), Alignment.Center) {
                                Icon(KubaiIcons.Download, null,
                                    tint = Color.White,
                                    modifier = Modifier.size(44.dp))
                            }
                            Spacer(Modifier.height(8.dp))
                            Text("Downloads", color = Color.White,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.Medium, maxLines = 1,
                                overflow = TextOverflow.Ellipsis)
                            Text(downloadsSub, color = Dim,
                                fontSize = 13.sp, maxLines = 1,
                                overflow = TextOverflow.Ellipsis)
                        }
                        // Liked card left this row (own tab now);
                        // Downloads keeps its half-row card size.
                        Spacer(Modifier.weight(1f))
                    }
                }
                items(smartLists.chunked(2)) { pair ->
                    Row(Modifier.fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 6.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        pair.forEach { smart ->
                            LibraryCoverCard(
                                name = smart.name,
                                sub = smart.sub ?: "${smart.count} songs",
                                seed = "smart:${smart.key}:${smart.name}",
                                customCover = null,
                                artUrls = listOf(smart.cover),
                                loading = playingKey == "smart:${smart.key}",
                                tag = "smart_card_${smart.key}",
                                playTag = "smart_play_${smart.key}",
                                modifier = Modifier.weight(1f),
                                onOpen = { actions.openDest(
                                    Dest.Smart(smart.key, smart.name)) },
                                onPlay = { playSmart(smart) },
                            )
                        }
                        if (pair.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
                items((playlists + shared).chunked(2)) { pair ->
                    PlaylistCardRow(pair, playingKey,
                        onOpen = { actions.openDest(
                            Dest.Playlist(it.id, it.name)) },
                        onPlay = { playPlaylist(it) })
                }
            }
            if (!loading && playlists.isEmpty() && shared.isEmpty()
                && smartLists.isEmpty() && likedCount == 0) {
                item {
                    Column(Modifier.fillMaxWidth().padding(32.dp),
                        horizontalAlignment = Alignment.CenterHorizontally) {
                        Box(Modifier.size(72.dp).clip(CircleShape)
                            .background(Card), Alignment.Center) {
                            Icon(KubaiIcons.Library, null, tint = Dim,
                                modifier = Modifier.size(32.dp))
                        }
                        Spacer(Modifier.height(16.dp))
                        Text("Songs you like live here", color = Color.White,
                            fontSize = 18.sp, fontWeight = FontWeight.Bold)
                        Spacer(Modifier.height(6.dp))
                        Text("Tap the heart on any song and it lands in your library.",
                            color = Dim, fontSize = 14.sp)
                    }
                }
            }
        }
        if (section == "albums") {
            // Honest empty states (bundle185). The old gate was
            // !loading, but loading clears before the liked
            // fetch that feeds this tab even starts, so the tab
            // claimed empty while still loading -- and forever
            // when liked tracks carry no album metadata or the
            // fetch failed. Wait for likedLoaded, name the real
            // case, and always leave an action.
            if (albums.isEmpty() && likedLoaded && !loading) {
                item {
                    Column(Modifier.fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 24.dp)) {
                        when {
                            likedError -> {
                                Text("Could not load your liked " +
                                    "songs, so albums can't be " +
                                    "grouped yet.",
                                    color = Dim, fontSize = 14.sp,
                                    modifier = Modifier
                                        .testTag("library_albums_error"))
                                Spacer(Modifier.height(12.dp))
                                PillBtn("Retry", active = true) { load() }
                            }
                            likedTracks.isNotEmpty() -> {
                                Text("Your liked songs don't carry " +
                                    "album info yet, so there's " +
                                    "nothing to group here.",
                                    color = Dim, fontSize = 14.sp,
                                    modifier = Modifier.testTag(
                                        "library_albums_no_metadata"))
                                Spacer(Modifier.height(12.dp))
                                PillBtn("See liked songs",
                                    active = true) { section = "liked" }
                            }
                            error.isBlank() -> {
                                Text("Albums from songs you like " +
                                    "land here.",
                                    color = Dim, fontSize = 14.sp,
                                    modifier = Modifier
                                        .testTag("library_albums_empty"))
                                Spacer(Modifier.height(12.dp))
                                PillBtn("See liked songs",
                                    active = true) { section = "liked" }
                            }
                            // Library itself failed: LoadingOrError
                            // above already shows that + Retry.
                        }
                    }
                }
            }
            if (!grid) {
                items(albums) { album ->
                    LibraryListRow(album.name, albumSub(album),
                        tag = "album_card_${album.name}",
                        onOpen = { openAlbum(album) }) {
                        Cover(album.cover, Modifier.size(48.dp), radius = 8,
                            desc = album.name, trimBars = true)
                    }
                }
            } else {
                items(albums.chunked(2)) { pair ->
                    Row(Modifier.fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 6.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        pair.forEach { album ->
                            LibraryCoverCard(
                                name = album.name,
                                sub = albumSub(album),
                                seed = "album:${album.artist}:${album.name}",
                                customCover = null,
                                artUrls = listOf(album.cover),
                                tag = "album_card_${album.name}",
                                modifier = Modifier.weight(1f),
                                onOpen = { openAlbum(album) },
                                onPlay = {
                                    if (album.tracks.isNotEmpty())
                                        actions.playQueue(album.tracks, 0)
                                    else openAlbum(album)
                                },
                            )
                        }
                        if (pair.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
            }
        }
        if (section == "liked") {
            // Liked tracks inline, newest first; tap plays the
            // liked queue from that song (same order as shown).
            if (likedLoaded && likedTracks.isEmpty()) {
                item {
                    Text("Nothing liked yet. Tap the heart on any " +
                        "song and it lands here.",
                        color = Dim, fontSize = 14.sp,
                        modifier = Modifier.padding(horizontal = 16.dp,
                            vertical = 24.dp)
                            .testTag("library_liked_empty"))
                }
            }
            if (!grid) {
                itemsIndexed(likedTracks) { i, t ->
                    TrackRow(t, actions,
                        onClick = { actions.playQueue(likedTracks, i) })
                }
            } else {
                // Grid parity (bundle185): cover cards, tap or
                // play starts the liked queue at that song, same
                // order as the list.
                items(likedTracks.withIndex().chunked(2)) { pair ->
                    Row(Modifier.fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 6.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        pair.forEach { (i, t) ->
                            LibraryCoverCard(
                                name = t.title,
                                sub = t.displayArtist,
                                seed = "liked:${t.videoId ?: t.id}",
                                customCover = null,
                                artUrls = listOf(t.art(320)),
                                tag = "liked_card_${t.videoId ?: t.id}",
                                modifier = Modifier.weight(1f),
                                onOpen = {
                                    actions.playQueue(likedTracks, i) },
                                onPlay = {
                                    actions.playQueue(likedTracks, i) },
                            )
                        }
                        if (pair.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
            }
        }
        if (section == "artists") {
            if (!loading && follows.isEmpty()) {
                item {
                    Text("Artists you follow land here.",
                        color = Dim, fontSize = 14.sp,
                        modifier = Modifier.padding(horizontal = 16.dp,
                            vertical = 24.dp))
                }
            }
            if (!grid) {
                items(follows) { (name, image) ->
                    LibraryListRow(name, "Artist",
                        tag = "artist_card_$name",
                        onOpen = { actions.openArtist(name) }) {
                        Box(Modifier.size(48.dp).clip(CircleShape)
                            .background(Highlight),
                            Alignment.Center) {
                            Text(name.take(1).uppercase(),
                                color = Color.White, fontSize = 20.sp,
                                fontWeight = FontWeight.Bold)
                            Cover(Api.mediaUrl(image),
                                Modifier.size(48.dp),
                                radius = 99, desc = name)
                        }
                    }
                }
            } else {
                // Grid parity (bundle185): round art + name,
                // three across; the toggle used to be ignored
                // here and Artists stayed a list in grid mode.
                items(follows.chunked(3)) { trio ->
                    Row(Modifier.fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 8.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        trio.forEach { (name, image) ->
                            Column(
                                Modifier.weight(1f)
                                    .clickable {
                                        actions.openArtist(name) }
                                    .testTag("artist_card_$name"),
                                horizontalAlignment =
                                    Alignment.CenterHorizontally,
                            ) {
                                Box(Modifier.fillMaxWidth()
                                    .aspectRatio(1f).clip(CircleShape)
                                    .background(
                                        Highlight),
                                    Alignment.Center) {
                                    Text(name.take(1).uppercase(),
                                        color = Color.White,
                                        fontSize = 32.sp,
                                        fontWeight = FontWeight.Bold)
                                    Cover(Api.mediaUrl(image),
                                        Modifier.fillMaxSize(),
                                        radius = 99, desc = name,
                                        border = false)
                                }
                                Spacer(Modifier.height(8.dp))
                                Text(name, color = Color.White,
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.Medium,
                                    textAlign = TextAlign.Center,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis)
                                Text("Artist", color = Dim,
                                    fontSize = 12.sp)
                            }
                        }
                        repeat(3 - trio.size) {
                            Spacer(Modifier.weight(1f))
                        }
                    }
                }
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

/** One Library cover card (playlist or smart mix): generated cover
 *  with the play button overlapping its bottom-right corner; tapping
 *  the card opens it, tapping play plays it. */
@Composable
fun LibraryCoverCard(
    name: String, sub: String, seed: String, customCover: String?,
    preset: String? = null, artUrls: List<String?> = emptyList(),
    loading: Boolean = false,
    tag: String? = null, playTag: String? = null,
    modifier: Modifier = Modifier,
    onOpen: () -> Unit, onPlay: () -> Unit,
) {
    Column(modifier.clickable { onOpen() }
        .then(if (tag != null) Modifier.testTag(tag) else Modifier)) {
        PlaylistCover(
            seed = seed, name = name,
            modifier = Modifier.fillMaxWidth().aspectRatio(1f), radius = 6,
            customCover = customCover, preset = preset, artUrls = artUrls,
            onPlay = onPlay, playSize = 38, playTag = playTag,
            loading = loading,
        )
        CardTextStack(type = null, title = name, sub = sub)
    }
}

@Composable
fun PlaylistCardRow(pair: List<PlaylistSummary>, playingKey: String?,
                    onOpen: (PlaylistSummary) -> Unit,
                    onPlay: (PlaylistSummary) -> Unit) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        pair.forEach { p ->
            LibraryCoverCard(
                name = p.name,
                sub = "${p.count} songs" + if (p.collab) " \u00b7 shared" else "",
                seed = "playlist:${p.id}:${p.name}",
                customCover = p.cover, preset = p.preset,
                loading = playingKey == "playlist:${p.id}",
                tag = "playlist_card_${p.id}",
                playTag = "playlist_play_${p.id}",
                modifier = Modifier.weight(1f),
                onOpen = { onOpen(p) },
                onPlay = { onPlay(p) },
            )
        }
        if (pair.size == 1) Spacer(Modifier.weight(1f))
    }
}


// ---------------------------------------------------------------- downloads

/** Per-song download control in track menus (Inkmic control states):
 *  Download / Pause / Resume / Retry / Remove download. */
@Composable
fun DownloadMenuItem(
    t: Track, download: DownloadRecord?, actions: Actions,
    onDone: () -> Unit,
) {
    val key = t.videoId ?: return
    val label = when (download?.status) {
        null -> "Download"
        DownloadStatus.QUEUED -> "Queued \u00b7 tap to pause"
        DownloadStatus.DOWNLOADING ->
            "Downloading ${download.percent}% \u00b7 tap to pause"
        DownloadStatus.PAUSED -> "Resume download"
        DownloadStatus.ERROR -> "Retry download"
        DownloadStatus.DONE -> "Remove download"
    }
    DropdownMenuItem(
        text = { Text(label, color = Color.White) },
        leadingIcon = {
            Icon(KubaiIcons.Download, null, tint = Color.White,
                modifier = Modifier.size(20.dp))
        },
        onClick = {
            onDone()
            when (download?.status) {
                null -> {
                    Downloads.enqueue(t)
                    actions.toast("Downloading ${t.title}")
                }
                DownloadStatus.QUEUED, DownloadStatus.DOWNLOADING -> {
                    Downloads.pause(key)
                    actions.toast("Download paused")
                }
                DownloadStatus.PAUSED, DownloadStatus.ERROR -> {
                    Downloads.resume(key)
                    actions.toast("Downloading ${t.title}")
                }
                DownloadStatus.DONE -> {
                    Downloads.remove(key)
                    actions.toast("Download removed")
                }
            }
        },
        modifier = Modifier.testTag("download_menu_$key"),
    )
}

/** Floating queue pill above the mini-player while downloads run
 *  (or sit paused): aggregate progress + pause/resume; tap opens
 *  the Downloads screen. */
@Composable
fun DownloadQueuePill(
    records: List<DownloadRecord>, active: Boolean, onOpen: () -> Unit,
    onDismissFailed: () -> Unit = {},
) {
    val queued = records.count { it.status == DownloadStatus.QUEUED }
    val downloading = records.count {
        it.status == DownloadStatus.DOWNLOADING
    }
    val paused = records.count { it.status == DownloadStatus.PAUSED }
    val failed = records.count { it.status == DownloadStatus.ERROR }
    val failedOnly = !active && paused == 0 && failed > 0
    val done = records.count { it.status == DownloadStatus.DONE }
    val totalBytes = records.filter {
        it.status == DownloadStatus.DOWNLOADING ||
            it.status == DownloadStatus.QUEUED
    }.sumOf { it.totalBytes }
    val gotBytes = records.filter {
        it.status == DownloadStatus.DOWNLOADING ||
            it.status == DownloadStatus.QUEUED
    }.sumOf { it.bytesDownloaded }
    val fraction = if (totalBytes > 0)
        (gotBytes.toFloat() / totalBytes).coerceIn(0f, 1f) else 0f
    var dragX by remember { mutableStateOf(0f) }
    var dragY by remember { mutableStateOf(0f) }
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 12.dp)
            .offset { IntOffset(dragX.toInt(), dragY.toInt()) }
            // iPhone Downloads:375 fades the pill out as it is
            // dragged away (1 - dist/160).
            .graphicsLayer {
                val dist = kotlin.math.abs(dragX) +
                    dragY.coerceAtLeast(0f)
                alpha = 1f - (dist / 160.dp.toPx()).coerceIn(0f, 0.75f)
            }
            .shadow(16.dp, RoundedCornerShape(99.dp))
            .clip(RoundedCornerShape(99.dp))
            .themisSurface(RoundedCornerShape(99.dp), CardRaised,
                alpha = 0.86f, lighten = 0.10f)
            .clickable { onOpen() }
            .pointerInput(failedOnly) {
                if (!failedOnly) return@pointerInput
                // iPhone thresholds are points (down > 36,
                // |x| > 64); the old raw-px 90/160 shrank on
                // dense screens, so the pill dismissed too easily.
                val dismissY = 36.dp.toPx()
                val dismissX = 64.dp.toPx()
                detectDragGestures(
                    onDragEnd = {
                        if (dragY > dismissY ||
                            kotlin.math.abs(dragX) > dismissX) {
                            onDismissFailed()
                        }
                        dragX = 0f; dragY = 0f
                    },
                    onDragCancel = { dragX = 0f; dragY = 0f },
                ) { change, amount ->
                    change.consume()
                    dragX += amount.x; dragY += amount.y
                }
            }
            .testTag("download_queue_pill"),
    ) {
        Row(
            Modifier.fillMaxWidth()
                .padding(start = 16.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(KubaiIcons.Download, null, tint = Color.White,
                modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    when {
                        failedOnly -> "$failed download" +
                            "${if (failed == 1) "" else "s"} failed"
                        active -> "Downloading ${downloading + queued} " +
                            "${if (downloading + queued == 1) "song" else "songs"}"
                        else -> "Downloads paused"
                    },
                    color = Color.White, fontSize = 13.sp,
                    fontWeight = FontWeight.Medium, maxLines = 1)
                Text(
                    when {
                        active && totalBytes > 0 ->
                            "${(fraction * 100).toInt()}% \u00b7 " +
                                "${fmtBytes(gotBytes)} of ${fmtBytes(totalBytes)}" +
                                if (done > 0) " \u00b7 $done done" else ""
                        active -> "$downloading downloading \u00b7 $queued queued" +
                            if (done > 0) " \u00b7 $done done" else ""
                        failedOnly -> "Tap to retry"
                        else -> "$paused paused \u00b7 tap to manage"
                    },
                    color = Dim, fontSize = 11.sp, maxLines = 1)
            }
            Box(
                Modifier.clip(CircleShape).background(Highlight)
                    .clickable {
                        when {
                            failedOnly -> Downloads.retryFailed()
                            active -> Downloads.pauseAll()
                            else -> Downloads.resumeAll()
                        }
                    }
                    .padding(horizontal = 14.dp, vertical = 8.dp)
                    .testTag("download_pill_pause"),
                contentAlignment = Alignment.Center,
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(
                        if (active) KubaiIcons.Pause else KubaiIcons.Play,
                        when {
                            failedOnly -> "Retry downloads"
                            active -> "Pause downloads"
                            else -> "Resume downloads"
                        },
                        tint = Color.White, modifier = Modifier.size(14.dp))
                    Spacer(Modifier.width(5.dp))
                    Text(when {
                        failedOnly -> "Retry"
                        active -> "Pause"
                        else -> "Resume"
                    },
                        color = Color.White, fontSize = 12.sp,
                        fontWeight = FontWeight.Medium)
                }
            }
            if (failedOnly) {
                IconButton(
                    onClick = onDismissFailed,
                    modifier = Modifier.size(36.dp)
                        .testTag("download_pill_dismiss"),
                ) {
                    Icon(KubaiIcons.X, "Dismiss download failed",
                        tint = Dim, modifier = Modifier.size(16.dp))
                }
            }
        }
        if (active) {
            Box(Modifier.fillMaxWidth().height(2.dp)
                .background(Color.White.copy(alpha = 0.16f))) {
                Box(Modifier.fillMaxWidth(fraction).height(2.dp)
                    .background(Color.White))
            }
        }
    }
}

private fun downloadStatusLine(rec: DownloadRecord): String =
    when (rec.status) {
        DownloadStatus.QUEUED -> "Queued"
        DownloadStatus.DOWNLOADING ->
            if (rec.totalBytes > 0)
                "Downloading ${rec.percent}% \u00b7 " +
                    "${fmtBytes(rec.bytesDownloaded)} of ${fmtBytes(rec.totalBytes)}"
            else "Downloading \u00b7 ${fmtBytes(rec.bytesDownloaded)}"
        DownloadStatus.PAUSED ->
            if (rec.totalBytes > 0)
                "Paused \u00b7 ${rec.percent}% \u00b7 ${fmtBytes(rec.bytesDownloaded)}"
            else "Paused"
        DownloadStatus.ERROR ->
            if (rec.bytesDownloaded > 0)
                "Failed \u00b7 ${fmtBytes(rec.bytesDownloaded)} saved" +
                    if (rec.error.isNotBlank()) " \u2014 ${rec.error}" else ""
            else "Failed" +
                if (rec.error.isNotBlank()) " \u2014 ${rec.error}" else ""
        DownloadStatus.DONE ->
            "Downloaded \u00b7 ${fmtBytes(rec.bytesDownloaded)}"
    }

/** Downloads: queue, paused/failed with resume/retry/cancel,
 *  downloaded songs (play offline), storage used/free, delete all. */
@Composable
fun DownloadsScreen(actions: Actions, onBack: () -> Unit) {
    val records by Downloads.records.collectAsState()
    var confirmDeleteAll by remember { mutableStateOf(false) }
    val active = records.filter {
        it.status == DownloadStatus.DOWNLOADING ||
            it.status == DownloadStatus.QUEUED
    }
    val paused = records.filter { it.status == DownloadStatus.PAUSED }
    val failed = records.filter { it.status == DownloadStatus.ERROR }
    val done = records.filter { it.status == DownloadStatus.DONE }
    val used = Downloads.storageBytes()
    val free = Downloads.freeBytes()

    if (confirmDeleteAll) {
        AlertDialog(
            containerColor = ThemisAppearance.sheetFill(CardRaised), shape = RoundedCornerShape(20.dp),
            titleContentColor = Color.White, textContentColor = Dim,
            onDismissRequest = { confirmDeleteAll = false },
            title = { Text("Delete all downloads?") },
            text = {
                Text("${records.size} songs \u00b7 ${fmtBytes(used)} " +
                    "will be removed from this phone.")
            },
            confirmButton = {
                TextButton(onClick = {
                    confirmDeleteAll = false
                    Downloads.removeAll()
                    actions.toast("Downloads deleted")
                }) { Text("Delete all", color = Color.White) }
            },
            dismissButton = {
                TextButton(onClick = { confirmDeleteAll = false }) {
                    Text("Cancel", color = Dim)
                }
            },
        )
    }

    LazyColumn(Modifier.fillMaxSize().testTag("downloads_screen")) {
        item {
            ScreenTitle(
                "Downloads",
                "${done.size} downloaded \u00b7 ${fmtBytes(used)} used" +
                    if (free > 0) " \u00b7 ${fmtBytes(free)} free" else "",
                onBack)
        }
        if (records.isEmpty()) {
            item {
                Column(
                    Modifier.fillMaxWidth().padding(32.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Box(Modifier.size(72.dp).clip(CircleShape)
                        .background(Card), Alignment.Center) {
                        Icon(KubaiIcons.Download, null, tint = Dim,
                            modifier = Modifier.size(32.dp))
                    }
                    Spacer(Modifier.height(16.dp))
                    Text("No downloads yet", color = Color.White,
                        fontSize = 18.sp, fontWeight = FontWeight.Bold)
                    Spacer(Modifier.height(6.dp))
                }
            }
        }
        if (done.isNotEmpty() || active.isNotEmpty() ||
            paused.isNotEmpty() || failed.isNotEmpty()) {
            item {
                Row(
                    Modifier.fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    if (done.isNotEmpty()) {
                        Button(
                            onClick = {
                                actions.playQueueNoFlow(
                                    done.map { it.track }, 0)
                            },
                            modifier = Modifier.weight(1f).height(46.dp)
                                .testTag("downloads_play_all"),
                        ) {
                            Icon(KubaiIcons.Play, null,
                                modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                            Text("Play offline", maxLines = 1,
                                softWrap = false)
                        }
                    }
                    if (active.isNotEmpty()) {
                        OutlinedButton(
                            onClick = { Downloads.pauseAll() },
                            modifier = Modifier.weight(1f).height(46.dp)
                                .testTag("downloads_pause_all"),
                        ) { Text("Pause all", maxLines = 1, softWrap = false) }
                    } else if (paused.isNotEmpty()) {
                        OutlinedButton(
                            onClick = { Downloads.resumeAll() },
                            modifier = Modifier.weight(1f).height(46.dp)
                                .testTag("downloads_resume_all"),
                        ) { Text("Resume all", maxLines = 1, softWrap = false) }
                    }
                    if (failed.isNotEmpty()) {
                        OutlinedButton(
                            onClick = { Downloads.retryFailed() },
                            modifier = Modifier.weight(1f).height(46.dp)
                                .testTag("downloads_retry_failed"),
                        ) {
                            Text("Retry ${failed.size}", maxLines = 1,
                                softWrap = false)
                        }
                    }
                }
            }
        }
        if (active.isNotEmpty()) {
            item { SectionHeader("Downloading") }
            items(active, key = { it.key }) { rec ->
                DownloadRow(rec, actions, doneTracks = done.map { it.track })
            }
        }
        if (paused.isNotEmpty() || failed.isNotEmpty()) {
            item { SectionHeader("Paused and failed") }
            items(paused + failed, key = { it.key }) { rec ->
                DownloadRow(rec, actions, doneTracks = done.map { it.track })
            }
        }
        if (done.isNotEmpty()) {
            item { SectionHeader("Downloaded") }
            items(done, key = { it.key }) { rec ->
                DownloadRow(rec, actions, doneTracks = done.map { it.track })
            }
        }
        if (records.isNotEmpty()) {
            item {
                Spacer(Modifier.height(16.dp))
                OutlinedButton(
                    onClick = { confirmDeleteAll = true },
                    modifier = Modifier.fillMaxWidth()
                        .padding(horizontal = 16.dp).height(46.dp)
                        .testTag("downloads_delete_all"),
                ) {
                    Text("Delete all downloads \u00b7 ${fmtBytes(used)}",
                        maxLines = 1, softWrap = false)
                }
                Spacer(Modifier.height(24.dp))
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DownloadRow(
    rec: DownloadRecord, actions: Actions, doneTracks: List<Track>,
) {
    val t = rec.track
    val dismissState = rememberSwipeToDismissBoxState(
        // Same 35% commit as the queue (iPhone full-swipe feel),
        // not Material's default half-width haul.
        positionalThreshold = { it * 0.35f },
        confirmValueChange = { value ->
            if (value == SwipeToDismissBoxValue.EndToStart) {
                Downloads.remove(rec.key)
                actions.toast(
                    if (rec.status == DownloadStatus.DONE)
                        "Download deleted" else "Download cancelled")
                true
            } else false
        })
    SwipeToDismissBox(
        state = dismissState,
        enableDismissFromStartToEnd = false,
        backgroundContent = {
            Box(Modifier.fillMaxSize().background(Color(0xFF3A1518))
                .padding(horizontal = 16.dp), Alignment.CenterEnd) {
                Icon(KubaiIcons.X, "Delete download",
                    tint = Color.White, modifier = Modifier.size(20.dp))
            }
        },
    ) {
    Column(
        Modifier.fillMaxWidth()
            .clickable {
                if (rec.status == DownloadStatus.DONE) {
                    val idx = doneTracks.indexOfFirst {
                        it.videoId == t.videoId
                    }.takeIf { it >= 0 } ?: 0
                    actions.playQueueNoFlow(doneTracks, idx)
                }
            }
            .padding(horizontal = 16.dp, vertical = 8.dp)
            .testTag("download_row_${rec.key}"),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Cover(LocalImports.coverUri(t.videoId)
            ?: Downloads.coverUri(t.videoId) ?: t.art(240),
                Modifier.size(48.dp), radius = 8, desc = t.title)
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(t.title, color = Color.White, maxLines = 1,
                    fontSize = 15.sp, fontWeight = FontWeight.Medium,
                    overflow = TextOverflow.Ellipsis)
                Text(t.displayArtist, color = Dim, maxLines = 1,
                    fontSize = 13.sp, overflow = TextOverflow.Ellipsis)
                Text(downloadStatusLine(rec), color = Dim, maxLines = 1,
                    fontSize = 12.sp, overflow = TextOverflow.Ellipsis)
            }
            when (rec.status) {
                DownloadStatus.DOWNLOADING, DownloadStatus.QUEUED -> {
                    IconButton(
                        onClick = { Downloads.pause(rec.key) },
                        modifier = Modifier.testTag(
                            "download_pause_${rec.key}"),
                    ) {
                        Icon(KubaiIcons.Pause, "Pause download",
                            tint = Color.White, modifier = Modifier.size(20.dp))
                    }
                }
                DownloadStatus.PAUSED, DownloadStatus.ERROR -> {
                    IconButton(
                        onClick = { Downloads.resume(rec.key) },
                        modifier = Modifier.testTag(
                            "download_resume_${rec.key}"),
                    ) {
                        Icon(KubaiIcons.Play,
                            if (rec.status == DownloadStatus.ERROR)
                                "Retry download" else "Resume download",
                            tint = Color.White, modifier = Modifier.size(20.dp))
                    }
                }
                DownloadStatus.DONE -> {
                    Icon(KubaiIcons.Check, "Downloaded",
                        tint = Color.White, modifier = Modifier.size(18.dp))
                }
            }
            IconButton(
                onClick = {
                    Downloads.remove(rec.key)
                    actions.toast(
                        if (rec.status == DownloadStatus.DONE)
                            "Download deleted" else "Download cancelled")
                },
                modifier = Modifier.testTag("download_remove_${rec.key}"),
            ) {
                Icon(KubaiIcons.X,
                    if (rec.status == DownloadStatus.DONE)
                        "Delete download" else "Cancel download",
                    tint = Dim, modifier = Modifier.size(18.dp))
            }
        }
        if (rec.status != DownloadStatus.DONE) {
            Spacer(Modifier.height(6.dp))
            Box(Modifier.fillMaxWidth().height(3.dp)
                .clip(RoundedCornerShape(99.dp))
                .background(Color.White.copy(alpha = 0.14f))) {
                Box(
                    Modifier.fillMaxWidth(
                        (rec.percent / 100f).coerceIn(0f, 1f))
                        .height(3.dp).background(Color.White))
            }
        }
    }
    }
}

// ---------------------------------------------------------------- detail screens

/** In-list search for Liked Songs (Excel 2026-12-22): deliberately
 *  SHORTER than full width -- 62% of the row, left aligned -- the
 *  full-width bar read too long on the iPhone Liked screen. Same
 *  Card/12dp/search-field look as the Search tab field. */
@Composable
fun LikedSearchBar(query: String, onQuery: (String) -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Row(
            Modifier.fillMaxWidth(0.62f).clip(RoundedCornerShape(12.dp))
                .themisSurface(RoundedCornerShape(12.dp), Card,
                    alpha = 0.62f, lighten = 0.22f)
                .padding(start = 14.dp, end = 2.dp, top = 4.dp, bottom = 4.dp)
                .testTag("liked_search"),
            verticalAlignment = Alignment.CenterVertically) {
            Icon(KubaiIcons.Search, null, tint = Dim,
                modifier = Modifier.size(20.dp))
            Spacer(Modifier.width(8.dp))
            Box(Modifier.weight(1f)) {
                if (query.isEmpty()) Text("Search liked…", color = Dim,
                    fontSize = 15.sp, maxLines = 1)
                BasicTextField(
                    query, onQuery,
                    modifier = Modifier.fillMaxWidth()
                        .testTag("liked_search_field"),
                    singleLine = true,
                    textStyle = TextStyle(color = Color.White, fontSize = 15.sp,
                        fontFamily = Figtree),
                    cursorBrush = SolidColor(Color.White),
                    keyboardOptions = KeyboardOptions(
                        imeAction = androidx.compose.ui.text.input.ImeAction.Search),
                )
            }
            if (query.isNotEmpty()) {
                IconButton(onClick = { onQuery("") },
                    Modifier.size(36.dp).testTag("liked_search_clear")) {
                    Icon(KubaiIcons.X, "Clear", tint = Color.White,
                        modifier = Modifier.size(18.dp))
                }
            }
        }
    }
}

private fun List<Track>.filterLiked(query: String): List<Track> {
    val q = query.trim().lowercase()
    if (q.isEmpty()) return this
    return filter {
        it.title.lowercase().contains(q) ||
            it.displayArtist.lowercase().contains(q)
    }
}

@Composable
fun TrackListScreen(title: String, tracks: List<Track>, actions: Actions,
                    searchable: Boolean = false, onBack: () -> Unit) {
    var query by remember(title) { mutableStateOf("") }
    val shown = if (searchable) tracks.filterLiked(query) else tracks
    LazyColumn(Modifier.fillMaxSize().imePadding()) {
        item {
            val totalMs = tracks.sumOf {
                if ((it.durationMs ?: 0) > 2000) it.durationMs ?: 0 else 0
            }
            ScreenTitle(title, "${tracks.size} songs" +
                if (totalMs > 0) " \u00b7 ${fmtApproxDuration(totalMs)}" else "",
                onBack)
        }
        if (searchable) item { LikedSearchBar(query) { query = it } }
        item { PlayAllRow(tracks, actions) }
        item {
            val unliked = tracks.filter {
                it.videoId != null && it.videoId !in actions.likedIds
            }
            if (unliked.isNotEmpty()) {
                PillBtn("Like all ${tracks.size} songs",
                    modifier = Modifier.padding(horizontal = 16.dp,
                        vertical = 6.dp).testTag("like_all")) {
                    unliked.forEach { actions.toggleLike(it) }
                    actions.toast("Liked ${unliked.size} songs")
                }
            }
        }
        if (searchable && shown.isEmpty() && query.isNotBlank()) {
            item {
                Text("No liked songs match \"${query.trim()}\"",
                    color = Dim, fontSize = 14.sp,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 16.dp)
                        .testTag("liked_search_empty"))
            }
        }
        itemsIndexed(shown) { i, t ->
            TrackRow(t, actions, onClick = { actions.playQueue(shown, i) })
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

@Composable
fun PlayAllRow(tracks: List<Track>, actions: Actions) {
    if (tracks.isEmpty()) return
    val downloadRecords by Downloads.records.collectAsState()
    val downloadable = tracks.filter { it.playable }
    val doneCount = downloadable.count { t ->
        downloadRecords.any {
            it.key == t.videoId && it.status == DownloadStatus.DONE
        }
    }
    val activeCount = downloadable.count { t ->
        downloadRecords.any {
            it.key == t.videoId &&
                (it.status == DownloadStatus.QUEUED ||
                    it.status == DownloadStatus.DOWNLOADING)
        }
    }
    Column {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Button(onClick = { actions.playQueue(tracks, 0) }, Modifier.weight(1f).height(48.dp)) {
                Icon(KubaiIcons.Play, null, modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(6.dp)); Text("Play", maxLines = 1, softWrap = false)
            }
            OutlinedButton(
                onClick = { actions.playQueue(spaceArtists(tracks.shuffled()), 0) },
                Modifier.weight(1f).height(48.dp),
            ) {
                Icon(KubaiIcons.Shuffle, null, modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(6.dp)); Text("Shuffle", maxLines = 1, softWrap = false)
            }
        }
        // Bulk download: queue every song here (3 at a time,
        // resumable). Already-downloaded songs are skipped.
        OutlinedButton(
            onClick = {
                val queued = Downloads.enqueueAll(downloadable)
                actions.toast(when {
                    queued > 0 -> "Downloading $queued songs"
                    doneCount == downloadable.size ->
                        "All ${downloadable.size} songs downloaded"
                    else -> "Already in the download queue"
                })
            },
            modifier = Modifier.fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 2.dp)
                .height(44.dp).testTag("download_all"),
        ) {
            Icon(KubaiIcons.Download, null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(6.dp))
            Text(when {
                doneCount == downloadable.size && downloadable.isNotEmpty() ->
                    "Downloaded \u00b7 $doneCount songs"
                activeCount > 0 ->
                    "Downloading \u00b7 $doneCount of ${downloadable.size}"
                doneCount > 0 ->
                    "Download all \u00b7 $doneCount of ${downloadable.size} done"
                else -> "Download all \u00b7 ${downloadable.size} songs"
            }, maxLines = 1, softWrap = false)
        }
    }
}

/** Decode a picked photo to a square JPEG (max 1024px, quality 86,
 *  same as iOS) ready for POST playlists/{id}/cover {image: base64}.
 *  Bounds-first decode with sampling so a huge photo never OOMs. */
fun encodeCoverJpeg(ctx: Context, uri: Uri): ByteArray? {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    ctx.contentResolver.openInputStream(uri)?.use {
        BitmapFactory.decodeStream(it, null, bounds)
    } ?: return null
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
    var sample = 1
    while (bounds.outWidth / (sample * 2) >= 1024 &&
        bounds.outHeight / (sample * 2) >= 1024) sample *= 2
    val opts = BitmapFactory.Options().apply { inSampleSize = sample }
    val bmp = ctx.contentResolver.openInputStream(uri)?.use {
        BitmapFactory.decodeStream(it, null, opts)
    } ?: return null
    val side = minOf(bmp.width, bmp.height)
    var square = Bitmap.createBitmap(bmp, (bmp.width - side) / 2,
        (bmp.height - side) / 2, side, side)
    if (side > 1024) square = Bitmap.createScaledBitmap(square, 1024, 1024, true)
    val out = ByteArrayOutputStream()
    if (!square.compress(Bitmap.CompressFormat.JPEG, 86, out)) return null
    return out.toByteArray()
}

@Composable
fun PlaylistScreen(id: String, name: String, actions: Actions, onBack: () -> Unit) {
    var tracks by remember { mutableStateOf<List<Track>>(emptyList()) }
    var title by remember { mutableStateOf(name) }
    var cover by remember { mutableStateOf<String?>(null) }
    var preset by remember { mutableStateOf<String?>(null) }
    var canEdit by remember { mutableStateOf(true) }
    var ownerName by remember { mutableStateOf<String?>(null) }
    var coverVersion by remember { mutableIntStateOf(0) }
    var uploading by remember { mutableStateOf(false) }
    var coverMenu by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    var showShareSheet by remember { mutableStateOf(false) }
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val hasLocalCover = remember(coverVersion, cover) {
        localCoverFile(ctx, id).let { it.exists() && it.length() > 0 }
    }
    fun load() {
        loading = true; error = ""
        scope.launch {
            runCatching { Api.get("playlists/$id") }
                .onSuccess {
                    title = it.optStr("name").ifBlank { name }
                    tracks = it.optJSONArray("items").tracks()
                    cover = Api.mediaUrl(it.optStr("cover").ifBlank { null })
                    preset = it.optStr("preset").ifBlank { null }
                    canEdit = when {
                        it.has("canEdit") -> it.optBoolean("canEdit", true)
                        it.has("can_edit") -> it.optBoolean("can_edit", true)
                        else -> it.optBoolean("owner", true)
                    }
                    // Share art v4 meta: owner name only when the
                    // payload actually carries one (owner is a
                    // boolean in the current payload; never print
                    // "true"). Absent = omitted from the card.
                    ownerName = listOf("owner_username",
                        "owner_display_name", "owner_name")
                        .firstNotNullOfOrNull { k ->
                            (it.opt(k) as? String)
                                ?.trim()?.takeIf { v -> v.isNotEmpty() } }
                        ?: (it.opt("owner") as? JSONObject)?.let { o ->
                            listOf("display_name", "username", "name")
                                .firstNotNullOfOrNull { k ->
                                    (o.opt(k) as? String)?.trim()
                                        ?.takeIf { v -> v.isNotEmpty() } } }
                }
                .onFailure { error = (it as? ApiException)?.message ?: "Could not load playlist." }
            loading = false
        }
    }
    LaunchedEffect(id) { load() }

    // Pencil beside the cover: upload your own photo. Saved locally
    // first (shows immediately, survives an upload failure), then
    // POSTed to the existing server endpoint iOS uses; on success
    // the server copy wins and the local file is dropped.
    fun uploadCover(uri: Uri) {
        if (uploading) return
        uploading = true
        scope.launch {
            val jpeg = withContext(Dispatchers.IO) {
                runCatching { encodeCoverJpeg(ctx, uri) }.getOrNull()
            }
            if (jpeg == null) {
                uploading = false
                actions.toast("That photo could not be read")
                return@launch
            }
            withContext(Dispatchers.IO) {
                runCatching {
                    val f = localCoverFile(ctx, id)
                    f.parentFile?.mkdirs()
                    f.writeBytes(jpeg)
                }
            }
            coverVersion++
            runCatching {
                Api.post("playlists/$id/cover", JSONObject().put("image",
                    Base64.encodeToString(jpeg, Base64.NO_WRAP)))
            }.onSuccess { resp ->
                val root = resp.optJSONObject("playlist") ?: resp
                val saved = Api.mediaUrl(root.optStr("cover").ifBlank { null })
                if (saved != null) {
                    cover = saved
                    preset = null
                    withContext(Dispatchers.IO) {
                        runCatching { localCoverFile(ctx, id).delete() }
                    }
                    coverVersion++
                }
                actions.toast("Cover photo saved")
            }.onFailure {
                actions.toast("Cover saved on this phone — upload failed")
            }
            uploading = false
        }
    }
    fun removeCover() {
        scope.launch {
            if (cover == null && preset == null) {
                withContext(Dispatchers.IO) {
                    runCatching { localCoverFile(ctx, id).delete() }
                }
                coverVersion++
                actions.toast("Using generated cover")
                return@launch
            }
            runCatching { Api.post("playlists/$id/cover", JSONObject()) }
                .onSuccess {
                    cover = null; preset = null
                    withContext(Dispatchers.IO) {
                        runCatching { localCoverFile(ctx, id).delete() }
                    }
                    coverVersion++
                    actions.toast("Using generated cover")
                }
                .onFailure { actions.toast("Could not remove cover") }
        }
    }
    val coverPicker = rememberLauncherForActivityResult(
        ActivityResultContracts.GetContent()) { uri ->
        if (uri != null) uploadCover(uri)
    }

    LazyColumn(Modifier.fillMaxSize()) {
        item { ScreenTitle(title, "${tracks.size} songs", onBack) }
        item { LoadingOrError(loading, error) { load() } }
        item {
            Box(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                PlaylistCover(
                    seed = "playlist:$id:$title", name = title,
                    modifier = Modifier.size(168.dp), radius = 20,
                    customCover = cover, preset = preset,
                    artUrls = tracks.take(4).map { it.art(480) },
                    coverVersion = coverVersion, loading = uploading,
                )
                // Bundle182: no play disc on cover (duplicated Play below).
                if (canEdit) {
                    Box(Modifier.align(Alignment.TopEnd).padding(8.dp)) {
                        Box(Modifier.touch48()
                            .buttonSemantics("Edit cover")
                            .clickable { coverMenu = true }
                            .testTag("playlist_cover_edit"),
                            Alignment.Center) {
                            Box(Modifier.size(36.dp).clip(CircleShape)
                                .background(CardRaised),
                                Alignment.Center) {
                                Icon(KubaiIcons.Pencil, null,
                                    tint = Color.White,
                                    modifier = Modifier.size(18.dp))
                            }
                        }
                        DropdownMenu(expanded = coverMenu,
                            onDismissRequest = { coverMenu = false },
                            containerColor = ThemisAppearance
                                .menuFill(CardRaised),
                            shape = RoundedCornerShape(16.dp)) {
                            DropdownMenuItem(
                                text = { Text("Upload photo", color = Color.White) },
                                onClick = {
                                    coverMenu = false
                                    coverPicker.launch("image/*")
                                })
                            if (cover != null || preset != null || hasLocalCover) {
                                DropdownMenuItem(
                                    text = { Text("Remove photo", color = Color.White) },
                                    onClick = {
                                        coverMenu = false
                                        removeCover()
                                    })
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(16.dp))
        }
        item { PlayAllRow(tracks, actions) }
        item {
            // Bundle182: one Share button + overflow (Share/invite).
            Row(Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.CenterVertically) {
                OutlinedButton(onClick = { showShareSheet = true },
                    modifier = Modifier.weight(1f).height(48.dp)
                        .testTag("playlist_share")) {
                    Icon(KubaiIcons.Share, null, Modifier.size(16.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("Share", maxLines = 1, softWrap = false)
                }
                Box {
                    var shareMenu by remember { mutableStateOf(false) }
                    IconButton(onClick = { shareMenu = true },
                        Modifier.size(48.dp).testTag("playlist_more")) {
                        Icon(KubaiIcons.MoreVertical, "More playlist options",
                            tint = Color.White, modifier = Modifier.size(20.dp))
                    }
                    DropdownMenu(expanded = shareMenu,
                        onDismissRequest = { shareMenu = false },
                        containerColor = ThemisAppearance.menuFill(CardRaised),
                        shape = RoundedCornerShape(16.dp)) {
                        // Bundle187: Share opens the share sheet;
                        // Save playlist art stays a direct row.
                        DropdownMenuItem(
                            text = { Text("Save playlist art", color = Color.White) },
                            onClick = {
                                shareMenu = false
                                scope.launch(kotlinx.coroutines.Dispatchers.IO) {
                                    val ok = runCatching { savePlaylistCard(ctx, title, tracks, ownerName) }
                                        .getOrDefault(false)
                                    actions.toast(if (ok) "Saved." else "Could not save the playlist card")
                                }
                            })
                        DropdownMenuItem(
                            text = { Text("Share / invite", color = Color.White) },
                            onClick = {
                                shareMenu = false
                                scope.launch {
                                    runCatching { Api.post("playlists/$id/collab") }
                                        .onSuccess {
                                            val url = it.optStr("url").ifBlank { "$BASE" }
                                            shareText(ctx, "Join my THEMIS playlist \"$title\": $url")
                                        }
                                        .onFailure { actions.toast("Sharing is not available for this playlist") }
                                }
                            })
                    }
                }
            }
        }
        itemsIndexed(tracks) { i, t ->
            TrackRow(t, actions, onClick = { actions.playQueue(tracks, i) })
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
    if (showShareSheet) PlaylistShareSheet(
        title, tracks, ShareLinks.playlist(id, title),
        ownerName, actions) { showShareSheet = false }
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
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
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
                // Liked Songs newest first (Excel 2026-12-22): server
                // appends new likes at the end, same as /likes. Other
                // smart mixes keep their server order.
                .onSuccess { tracks = if (key == "liked") it.reversed() else it }
                .onFailure { error = (it as? ApiException)?.message ?: "Could not load this mix." }
            loading = false
        }
    }
    var query by remember(key) { mutableStateOf("") }
    val shown = if (key == "liked") tracks.filterLiked(query) else tracks
    LaunchedEffect(key) { load() }
    LazyColumn(Modifier.fillMaxSize().imePadding()) {
        item { ScreenTitle(name, "${tracks.size} songs", onBack) }
        if (key == "liked") item { LikedSearchBar(query) { query = it } }
        item { LoadingOrError(loading, error) { load() } }
        item {
            Box(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                PlaylistCover(
                    seed = "smart:$key:$name", name = name,
                    modifier = Modifier.size(168.dp), radius = 20,
                    artUrls = tracks.take(4).map { it.art(480) },
                )
                // Bundle182: no play disc on cover (duplicated Play below).
            }
            Spacer(Modifier.height(16.dp))
        }
        item { PlayAllRow(tracks, actions) }
        if (!loading && error.isBlank() && tracks.isEmpty()) {
            item {
                Text("No songs here yet.", color = Dim, fontSize = 14.sp,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 16.dp)
                        .testTag("smart_empty"))
            }
        }
        if (key == "liked" && shown.isEmpty() && query.isNotBlank()) {
            item {
                Text("No liked songs match \"${query.trim()}\"",
                    color = Dim, fontSize = 14.sp,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 16.dp)
                        .testTag("liked_search_empty"))
            }
        }
        itemsIndexed(shown) { i, t ->
            TrackRow(t, actions, onClick = { actions.playQueue(shown, i) })
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

@Composable
fun ArtistScreen(name: String, actions: Actions, onBack: () -> Unit) {
    val ctx = LocalContext.current
    // "datfootdive - Topic" never reaches the header/API as-is.
    val displayName = primaryArtistName(name).ifBlank { name.trim() }
    var image by remember { mutableStateOf<String?>(null) }
    var bio by remember { mutableStateOf<String?>(null) }
    var tracks by remember { mutableStateOf<List<Track>>(emptyList()) }
    // Release rows keep cover/type/year (0.5.8: they were dropped).
    data class Release(val name: String, val sub: String, val type: String,
                       val year: String, val cover: String?,
                       val tracks: List<Track>)
    var releases by remember { mutableStateOf<List<Release>>(emptyList()) }
    // Artist meta the server sends but applyPayload used to drop.
    var genres by remember { mutableStateOf<List<String>>(emptyList()) }
    var origin by remember { mutableStateOf("") }
    var born by remember { mutableStateOf("") }
    var followers by remember { mutableStateOf(0L) }
    var listeners by remember { mutableStateOf(0L) }
    var songCount by remember { mutableStateOf(0L) }
    var bioExpanded by remember { mutableStateOf(false) }
    var showAllSongs by remember { mutableStateOf(false) }
    var similar by remember { mutableStateOf<List<Pair<String, String?>>>(emptyList()) }
    var following by remember { mutableStateOf<Boolean?>(null) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    var showShareSheet by remember { mutableStateOf(false) }
    var loadSeq by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()

    /** Merge one artist payload (fast, extras, or legacy full) into
     *  the screen. Only fields actually present replace what's on
     *  screen, so extras can never blank the fast first paint. */
    fun applyPayload(raw: JSONObject) {
        val o = raw.optJSONObject("extras") ?: raw.optJSONObject("artist") ?: raw
        val img = listOf("image", "picture", "avatar", "photo",
                "banner", "header_image", "thumbnail", "cover", "artwork")
            .firstNotNullOfOrNull { o.optStr(it).ifBlank { null } }
        if (img != null && image == null) {
            image = Api.mediaUrl(Track.hiResExternal(img, 1280))
        }
        val b = listOf("bio", "description", "about")
            .firstNotNullOfOrNull { o.optStr(it).ifBlank { null } }
        if (b != null) bio = b
        val newTracks = listOf("tracks", "top_tracks", "songs", "items")
            .firstNotNullOfOrNull { key ->
                o.optJSONArray(key).tracks().takeIf { it.isNotEmpty() }
            }
        if (newTracks != null && newTracks.size >= tracks.size) tracks = newTracks
        // Meta fields (genres/origin/born/followers/listeners/count):
        // parse every alias the payloads use, never invent values.
        val g = mutableListOf<String>()
        o.optJSONArray("genres")?.let { a ->
            for (i in 0 until a.length()) {
                val v = a.optJSONObject(i)?.optStr("name")
                    ?: a.optStr(i)
                if (v.isNotBlank()) g += v
            }
        }
        if (g.isEmpty()) o.optStr("genre").takeIf { it.isNotBlank() }
            ?.let { g += it }
        if (g.isNotEmpty()) genres = g.distinct().take(4)
        listOf("origin", "from", "hometown", "country", "birthplace")
            .firstNotNullOfOrNull { o.optStr(it).takeIf { v -> v.isNotBlank() && v != "null" } }
            ?.let { origin = it }
        listOf("born", "birth_date", "date_of_birth", "formed")
            .firstNotNullOfOrNull { o.optStr(it).takeIf { v -> v.isNotBlank() && v != "null" } }
            ?.let { born = it }
        fun countOf(vararg keys: String): Long =
            keys.firstNotNullOfOrNull { k ->
                o.optLong(k, 0L).takeIf { it > 0 }
            } ?: 0L
        countOf("followers", "follower_count", "followers_count")
            .takeIf { it > 0 }?.let { followers = it }
        countOf("monthly_listeners", "listeners", "listener_count")
            .takeIf { it > 0 }?.let { listeners = it }
        countOf("song_count", "track_count", "count", "total_tracks")
            .takeIf { it > 0 }?.let { songCount = it }
        val rel = mutableListOf<Release>()
        o.optJSONArray("releases")?.let { arr ->
            for (i in 0 until arr.length()) {
                val r = arr.optJSONObject(i) ?: continue
                val items = (r.optJSONArray("items") ?: r.optJSONArray("tracks")).tracks()
                if (items.isNotEmpty()) {
                    val cover = listOf("cover", "thumbnail", "image",
                        "artwork").firstNotNullOfOrNull {
                        r.optStr(it).ifBlank { null } }
                    rel += Release(
                        name = r.optStr("name")
                            .ifBlank { r.optStr("title") },
                        sub = listOf(r.optStr("type"),
                            r.optStr("year"))
                            .filter { it.isNotBlank() }
                            .joinToString(" \u00b7 "),
                        type = r.optStr("type").lowercase(),
                        year = r.optStr("year"),
                        cover = Api.mediaUrl(cover?.let {
                            Track.hiResExternal(it, 480) })
                            ?: items.firstOrNull()?.art(480),
                        tracks = items,
                    )
                }
            }
        }
        if (rel.isNotEmpty()) releases = rel
        val sim = mutableListOf<Pair<String, String?>>()
        (o.optJSONArray("similar") ?: o.optJSONArray("similar_artists")
            ?: o.optJSONArray("related"))?.let { arr ->
            for (i in 0 until arr.length()) {
                val entry = arr.optJSONObject(i) ?: continue
                val n = cleanArtistName(entry.optStr("name"))
                if (n.isNotBlank()) sim += n to Api.mediaUrl(
                    listOf("thumbnail", "image", "cover", "artwork")
                        .firstNotNullOfOrNull {
                            entry.optStr(it).ifBlank { null }
                        }?.let { Track.hiResExternal(it, 480) })
            }
        }
        if (sim.isNotEmpty()) similar = sim
    }

    /** Skeleton is never infinite: artist?fast=1 first paint
     *  (12s timeout), then artist/extras merged in (15s). If fast
     *  fails/times out, extras is the fallback paint; if that also
     *  fails, the legacy full payload gets one bounded try. Every
     *  path ends in content or error+retry -- loading always clears. */
    fun load() {
        val seq = ++loadSeq
        loading = true; error = ""
        scope.launch {
            var painted = false
            var lastError: String? = null
            // Detached fetch + timed await (OkHttp execute ignores
            // cancellation; plain withTimeout would wait it out).
            suspend fun fetchArtist(
                timeoutMs: Long, block: suspend () -> JSONObject,
            ): JSONObject? {
                val deferred = scope.async {
                    runCatching { block() }
                        .onFailure { lastError = (it as? ApiException)?.message }
                        .getOrNull()
                }
                return withTimeoutOrNull(timeoutMs) { deferred.await() }
            }
            val fast = fetchArtist(12_000) { Api.artistFast(displayName) }
            if (seq != loadSeq) return@launch
            if (fast != null) {
                applyPayload(fast)
                painted = true
                loading = false // first paint: skeleton done
            }
            val extras = fetchArtist(15_000) { Api.artistExtras(displayName) }
            if (seq != loadSeq) return@launch
            if (extras != null) {
                applyPayload(extras)
                painted = true
                loading = false
            }
            if (!painted) {
                // Timeout/endpoint fallback: legacy full payload,
                // still bounded so the skeleton cannot hang.
                val full = fetchArtist(15_000) { Api.artistFull(displayName) }
                if (seq != loadSeq) return@launch
                if (full != null) {
                    applyPayload(full)
                    painted = true
                }
            }
            if (seq != loadSeq) return@launch
            loading = false
            if (!painted) {
                error = lastError?.ifBlank { null }
                    ?: "Could not load $displayName. Check your connection and retry."
            }
            Api.logProof(
                "artist $displayName painted=$painted tracks=${tracks.size} " +
                    "releases=${releases.size} similar=${similar.size}")
            // Bundle198: similar-artists fallback when the
            // payload carried none (similar route, then
            // search-derived artists).
            if (painted && similar.isEmpty()) {
                val fb = similarArtistsFallback(displayName)
                if (seq == loadSeq && fb.isNotEmpty()) similar = fb
            }
        }
        // Follow state rides separately; it never blocks the page.
        scope.launch {
            runCatching {
                val f = Api.get("follows").optJSONArray("follows")
                var found = false
                if (f != null) for (i in 0 until f.length()) {
                    val fo = f.optJSONObject(i)
                    val n = fo?.optStr("name") ?: f.optStr(i)
                    if (cleanArtistName(n).equals(displayName, ignoreCase = true))
                        found = true
                }
                if (seq == loadSeq) following = found
            }
        }
    }
    LaunchedEffect(displayName) { load() }

    LazyColumn(Modifier.fillMaxSize()) {
        item {
            // HERO, iPhone artist page: art full-bleed 370dp and
            // fades into the page background; name sits below on
            // the background, not on the photo. Payload image
            // first, else the top track's art at 1280 (Android
            // used to show a blank card when the payload carried
            // no artist image).
            val heroArt = image ?: tracks.firstOrNull()?.art(1280)
                ?: releases.firstOrNull()?.cover
            Box(Modifier.fillMaxWidth().height(370.dp)
                .background(Card)) {
                Cover(heroArt, Modifier.fillMaxSize(), radius = 0,
                    desc = displayName,
                    fallbacks = tracks.take(3)
                        .flatMap { it.artFallbacks() })
                Box(Modifier.fillMaxSize().background(
                    Brush.verticalGradient(
                        0f to Color.Transparent,
                        0.55f to Color.Black.copy(alpha = 0.55f),
                        1f to Color.Black)))
                Box(Modifier.padding(12.dp).touch48()
                    .buttonSemantics("Back")
                    .clickable { onBack() }.testTag("artist_back"),
                    Alignment.Center) {
                    Box(Modifier.size(40.dp).clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.55f)),
                        Alignment.Center) {
                        Icon(KubaiIcons.ChevronLeft, null,
                            tint = Color.White,
                            modifier = Modifier.size(24.dp))
                    }
                }
            }
            Column(Modifier.padding(horizontal = 18.dp)
                .padding(top = 14.dp)) {
                Text(displayName, color = Color.White, fontSize = 28.sp,
                    fontWeight = FontWeight.Bold,
                    letterSpacing = (-0.5).sp,
                    modifier = Modifier.testTag("artist_name"))
                val meta = listOf(
                    genres.joinToString(" · "),
                    origin.takeIf { it != "null" } ?: "", born.takeIf { it.isNotBlank() && it != "null" }
                        ?.let { "Born $it" } ?: "",
                ).filter { it.isNotBlank() }.joinToString(" · ")
                if (meta.isNotBlank()) {
                    Spacer(Modifier.height(4.dp))
                    Text(meta, color = Dim, fontSize = 13.sp,
                        modifier = Modifier.testTag("artist_meta"))
                }
                val counts = listOf(
                    if (listeners > 0)
                        "${fmtCount(listeners)} monthly listeners" else "",
                    if (followers > 0)
                        "${fmtCount(followers)} followers" else "",
                    if (songCount > 0) "$songCount songs"
                    else if (tracks.isNotEmpty())
                        "${tracks.size} songs" else "",
                ).filter { it.isNotBlank() }.joinToString(" · ")
                if (counts.isNotBlank()) {
                    Spacer(Modifier.height(2.dp))
                    Text(counts, color = Dim, fontSize = 13.sp,
                        modifier = Modifier.testTag("artist_listeners"))
                }
            }
        }
        item { LoadingOrError(loading, error) { load() } }
        item {
            // Custom pills, all 48dp: Material Button/OutlinedButton
            // squeezed "Radio" to "Radi/o", left a stray bar in the
            // play pill and gave uneven heights. Play is a fixed
            // 64dp white pill, Radio takes the slack (icon + single
            // line), share a 48dp circle, Follow intrinsic.
            Row(
                Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                // Build 167 twin (Excel, iPhone artist page): while
                // this artist is the one playing, the pill switches
                // to pause and a tap pauses/resumes in place -- it
                // used to keep the play glyph and restart the list.
                // Another artist playing keeps the play glyph.
                val artistActive = actions.currentTrack?.let { cur ->
                    cleanArtistName(cur.displayArtist).equals(displayName, ignoreCase = true) ||
                        (tracks.any { it.id == cur.id } &&
                            actions.queue.map { it.id }.toSet() == tracks.map { it.id }.toSet())
                } == true
                val artistShowsPause = artistActive && actions.playerPlaying
                Box(Modifier.width(64.dp).height(48.dp)
                    .clip(RoundedCornerShape(99.dp)).background(Color.White)
                    .clickable {
                        if (artistActive) actions.togglePlayer()
                        else if (tracks.isNotEmpty())
                            actions.playQueueContext(tracks, 0, displayName)
                    }.testTag("artist_play"),
                    Alignment.Center) {
                    Icon(if (artistShowsPause) KubaiIcons.Pause else KubaiIcons.Play,
                        if (artistShowsPause) "Pause" else "Play", tint = Color.Black,
                        modifier = Modifier.size(22.dp))
                }
                Box(Modifier.weight(1f).height(48.dp)
                    .clip(RoundedCornerShape(99.dp))
                    .background(CardRaised)
                    .clickable {
                        scope.launch {
                            // Artist radio: endless, leaves the catalogue behind.
                            val radio = runCatching {
                                Api.artistRadio(displayName, actions.userId, emptyList())
                            }.getOrDefault(emptyList())
                            if (radio.isNotEmpty()) actions.playQueueContext(spaceArtists(radio), 0, displayName)
                            else actions.toast("Radio is not available for $displayName yet")
                        }
                    }.testTag("artist_radio"),
                    Alignment.Center) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(KubaiIcons.Radio, null, tint = Color.White,
                            modifier = Modifier.size(20.dp))
                        Spacer(Modifier.width(7.dp))
                        Text("Radio", color = Color.White, fontSize = 15.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 1, softWrap = false)
                    }
                }
                Box(Modifier.size(48.dp).clip(CircleShape)
                    .background(CardRaised)
                    .clickable { showShareSheet = true }
                    .testTag("artist_share"),
                    Alignment.Center) {
                    Icon(KubaiIcons.Share2, "Share artist", tint = Color.White,
                        modifier = Modifier.size(22.dp))
                }
                following?.let { isFollowing ->
                    // iOS: Follow = white capsule, black text,
                    // no border (was white-alpha outline).
                    Box(Modifier.height(48.dp)
                        .clip(RoundedCornerShape(99.dp))
                        .background(Color.White)
                        .clickable {
                            following = !isFollowing
                            scope.launch {
                                runCatching { Api.toggleFollow(displayName) }
                                    .onSuccess { following = it }
                                    .onFailure { following = isFollowing }
                            }
                        }.padding(horizontal = 16.dp),
                        Alignment.Center) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            if (!isFollowing) {
                                Icon(KubaiIcons.UserPlus, null, tint = Color.Black,
                                    modifier = Modifier.size(19.dp))
                                Spacer(Modifier.width(6.dp))
                            }
                            Text(if (isFollowing) "Following" else "Follow",
                                color = if (isFollowing)
                                    Color.Black.copy(alpha = 0.6f)
                                    else Color.Black, fontSize = 15.sp,
                                fontWeight = FontWeight.Bold,
                                maxLines = 1, softWrap = false)
                        }
                    }
                }
            }
        }
        if (tracks.isNotEmpty()) {
            item {
                Row(Modifier.padding(horizontal = 16.dp)
                    .padding(bottom = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    PillBtn("Shuffle", modifier = Modifier.weight(1f)
                        .testTag("artist_shuffle")) {
                        actions.playQueueContext(
                            spaceArtists(tracks.shuffled()), 0,
                            displayName)
                    }
                    var makingMix by remember {
                        mutableStateOf(false) }
                    PillBtn(if (makingMix)
                            "Making $displayName mix\u2026"
                            else "Make playlist",
                        modifier = Modifier.weight(1f)
                        .testTag("artist_make_playlist")) {
                        if (makingMix) return@PillBtn
                        makingMix = true
                        scope.launch {
                            // Bundle191 Rema case: one bounded
                            // 20s from-artist call + one quiet
                            // retry, busy text on the pill --
                            // never 50 sequential posts spinning.
                            var created: PlaylistSummary? = null
                            for (attempt in 0..1) {
                                if (attempt == 1) delay(1_500)
                                created = runCatching {
                                    val o = Api.playlistFromArtist(
                                        displayName)
                                    PlaylistSummary.from(
                                        o.optJSONObject("playlist") ?: o)
                                        .takeIf { it.id.isNotBlank() }
                                }.getOrNull()
                                if (created != null) break
                            }
                            makingMix = false
                            if (created == null) {
                                actions.toast("Tap Make playlist " +
                                    "to try again")
                            } else {
                                actions.toast(
                                    "Playlist ${created.name} \u00b7 " +
                                    "20 songs from their catalogue")
                            }
                        }
                    }
                }
            }
            // Latest release card -> release page (TrackList + like-all).
            releases.firstOrNull()?.let { latest ->
                item {
                    SectionHeader("Latest release")
                    Row(Modifier.fillMaxWidth()
                        .clickable {
                            actions.openDest(Dest.TrackList(
                                latest.name.ifBlank { "Latest release" },
                                latest.tracks))
                        }
                        .padding(horizontal = 16.dp, vertical = 6.dp)
                        .testTag("artist_latest_release"),
                        verticalAlignment = Alignment.CenterVertically) {
                        Cover(latest.cover, Modifier.size(64.dp), radius = 10,
                            desc = latest.name)
                        Spacer(Modifier.width(14.dp))
                        Column(Modifier.weight(1f)) {
                            Text(latest.name, color = Color.White,
                                fontSize = 16.sp,
                                fontWeight = FontWeight.Medium,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis)
                            Text(listOf(latest.sub,
                                "${latest.tracks.size} songs")
                                .filter { it.isNotBlank() }
                                .joinToString(" · "),
                                color = Dim, fontSize = 13.sp)
                        }
                        Text("›", color = Dim, fontSize = 22.sp)
                    }
                }
            }
            // Liked songs by this artist.
            val likedHere = tracks.filter {
                it.videoId != null && it.videoId in actions.likedIds }
            if (likedHere.isNotEmpty()) {
                item {
                    Row(Modifier.fillMaxWidth()
                        .clickable {
                            actions.openDest(Dest.TrackList(
                                "Liked · $displayName", likedHere))
                        }
                        .padding(horizontal = 16.dp, vertical = 10.dp)
                        .testTag("artist_liked"),
                        verticalAlignment = Alignment.CenterVertically) {
                        Icon(KubaiIcons.HeartFilled, null,
                            tint = Color.White,
                            modifier = Modifier.size(20.dp))
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Text("Liked songs", color = Color.White,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.Medium)
                            Text("${likedHere.size} songs", color = Dim,
                                fontSize = 13.sp)
                        }
                        Text("›", color = Dim, fontSize = 22.sp)
                    }
                }
            }
        }
        bio?.let { b ->
            item {
                Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                    SectionHeader("About")
                    Text(b, color = Dim,
                        maxLines = if (bioExpanded) Int.MAX_VALUE else 4,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.testTag("artist_about"))
                    if (b.length > 220) {
                        Text(if (bioExpanded) "Show less" else "More",
                            color = Color.White, fontSize = 13.sp,
                            fontWeight = FontWeight.Bold,
                            modifier = Modifier
                                .clickable { bioExpanded = !bioExpanded }
                                .padding(vertical = 6.dp)
                                .testTag("artist_about_more"))
                    }
                }
            }
        }
        if (!loading && error.isBlank() && tracks.isEmpty()) {
            item {
                Text("No songs for $displayName yet.", color = Dim,
                    modifier = Modifier.padding(24.dp))
            }
        }
        if (tracks.isNotEmpty()) {
            item { SectionHeader("Popular") }
            itemsIndexed(tracks.take(10)) { i, t ->
                TrackRow(t, actions, rank = i + 1,
                    onClick = { actions.playQueueContext(tracks, i, displayName) })
            }
            if (tracks.size > 10) {
                item {
                    Text(if (showAllSongs) "Show less"
                        else "All songs (${tracks.size})",
                        color = Color.White, fontSize = 14.sp,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier
                            .clickable { showAllSongs = !showAllSongs }
                            .padding(horizontal = 16.dp, vertical = 10.dp)
                            .testTag("artist_all_songs"))
                }
                if (showAllSongs) {
                    itemsIndexed(tracks.drop(10)) { i, t ->
                        TrackRow(t, actions,
                            onClick = { actions.playQueueContext(
                                tracks, i + 10, displayName) })
                    }
                }
            }
        }
        // Albums / Singles shelves -> release page per card.
        for ((shelfTitle, shelf) in listOf(
            "Albums" to releases.filter {
                it.type.contains("album") || it.tracks.size > 3 },
            "Singles" to releases.filter {
                it.type.contains("single") || it.tracks.size <= 3 },
        )) {
            if (shelf.isEmpty()) continue
            item(key = "shelf-$shelfTitle") {
                SectionHeader(shelfTitle)
                val relCardDp = shelfCardDp(
                    androidx.compose.ui.platform.LocalConfiguration.current
                        .screenWidthDp).dp
                LazyRow(Modifier.fillMaxWidth()
                    .testTag("artist_shelf_$shelfTitle"),
                    contentPadding = PaddingValues(horizontal = 18.dp),
                    horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    items(shelf) { rel ->
                        Column(Modifier.width(relCardDp)
                            .clickable {
                                actions.openDest(Dest.TrackList(
                                    rel.name.ifBlank { shelfTitle },
                                    rel.tracks))
                            }
                            .testTag("artist_release_${rel.name}")) {
                            Cover(rel.cover, Modifier.size(relCardDp),
                                radius = 6, desc = rel.name, border = false)
                            CardTextStack(
                                type = when (rel.type.lowercase()) {
                                    "ep" -> "EP"
                                    "" -> null
                                    else -> rel.type.replaceFirstChar {
                                        it.uppercase() }
                                },
                                title = rel.name, sub = rel.sub)
                        }
                    }
                }
                Spacer(Modifier.height(10.dp))
            }
        }
        if (similar.isNotEmpty()) {
            item { SectionHeader("Similar artists") }
            item {
                val simCardDp = shelfCardDp(
                    androidx.compose.ui.platform.LocalConfiguration.current
                        .screenWidthDp).dp
                LazyRow(Modifier.fillMaxWidth(),
                    contentPadding = PaddingValues(horizontal = 18.dp),
                    horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    items(similar) { (n, img) ->
                        Column(Modifier.width(simCardDp)
                            .clickable { actions.openArtist(n) }) {
                            Cover(img, Modifier.size(simCardDp),
                                radius = 999, desc = n, border = false,
                                fallbacks = tracks.take(2)
                                    .map { it.art(480) })
                            CardTextStack(type = "Artist", title = n,
                                sub = null)
                        }
                    }
                }
                Spacer(Modifier.height(16.dp))
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
    if (showShareSheet) ArtistShareSheet(
        displayName, tracks.firstOrNull(),
        ShareLinks.artist(displayName), actions) {
        showShareSheet = false
    }
}


// ---------------------------------------------------------------- inbox / notes

@Composable
fun NoteAvatar(picture: String?, name: String, size: Int = 56) {
    if (!picture.isNullOrBlank()) {
Cover(picture, Modifier.size(size.dp), radius = 99)
    } else {
        Box(Modifier.size(size.dp).clip(CircleShape).background(Card)
            , Alignment.Center) {
            Text(name.trim().firstOrNull()?.uppercase() ?: "?",
                color = Color.White, fontWeight = FontWeight.Bold,
                fontSize = (size / 2.6).sp)
        }
    }
}

/** Note popup card (iPhone SongNoteSheet): who shared it, big
 *  art with lyric line, Play/Pause (stop) for the preview,
 *  Add to queue / Play next, Like, Change song (own) or View
 *  profile (friend). Art tap toggles play, double-tap likes. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SongNoteSheet(note: FriendNote, track: Track?,
                  actions: Actions?,
                  onChangeSong: (() -> Unit)?,
                  onViewProfile: (() -> Unit)?,
                  onDismiss: () -> Unit) {
    val sheetState = rememberModalBottomSheetState(
        skipPartiallyExpanded = true)
    val isCurrent = track != null && track.videoId != null &&
        track.videoId == actions?.currentVideoId
    // Bundle190: heart likes the NOTE (count shown, own note
    // disabled), chosen clip plays on the clip player, lyrics
    // beneath the title synced to the clip/main clock.
    val scope = rememberCoroutineScope()
    val clipPlayer = rememberNoteClipPlayer(actions)
    val hasClip = note.clipDurationMs > 0L
    val clipPlaying = clipPlayer.playing &&
        clipPlayer.videoId == track?.videoId
    val playingThis = if (hasClip) clipPlaying
        else isCurrent && actions?.playerPlaying == true
    var noteLiked by remember(note.handle, note.videoId) {
        mutableStateOf(note.likedByMe)
    }
    var likeCount by remember(note.handle, note.videoId) {
        mutableIntStateOf(note.likeCount)
    }
    var lyricLines by remember(track?.videoId) {
        mutableStateOf<List<Pair<Long, String>>>(emptyList())
    }
    var plainLyrics by remember(track?.videoId) {
        mutableStateOf<String?>(null)
    }
    fun toggleNoteLike() {
        if (note.isSelf || note.handle.isBlank()) return
        val next = !noteLiked
        noteLiked = next
        likeCount = (likeCount + if (next) 1 else -1)
            .coerceAtLeast(0)
        scope.launch {
            runCatching { Api.likeNote(note.handle, next) }
                .onSuccess { o ->
                    likeCount = o.optInt("like_count", likeCount)
                        .coerceAtLeast(0)
                    if (o.has("liked_by_me"))
                        noteLiked = o.optBoolean("liked_by_me")
                }
                .onFailure {
                    noteLiked = !next
                    likeCount = (likeCount + if (next) -1 else 1)
                        .coerceAtLeast(0)
                }
        }
    }
    // iPhone Chat:1858 double-tap: heart burst + light haptic.
    var burst by remember(track?.videoId) { mutableStateOf(false) }
    val haptics = LocalHapticFeedback.current
    LaunchedEffect(burst) {
        if (burst) { delay(650); burst = false }
    }
    LaunchedEffect(track?.videoId) {
        val t = track ?: return@LaunchedEffect
        val entry = LyricsCache.load(t) ?: return@LaunchedEffect
        lyricLines = entry.lines.filter { it.second.isNotBlank() }
        plainLyrics = entry.plain?.lines()
            ?.map { it.trim() }?.filter { it.isNotEmpty() }
            ?.take(2)?.joinToString("\n")
    }
    // Chosen clip auto-plays on open (tray tap contract);
    // old no-clip notes keep full-song main-player play.
    LaunchedEffect(track?.videoId, hasClip) {
        val t = track ?: return@LaunchedEffect
        if (hasClip) clipPlayer.play(
            t, note.clipStartMs, note.clipDurationMs)
    }
    fun togglePlay() {
        val acts = actions ?: return
        val t = track ?: return
        if (hasClip) {
            if (clipPlaying) clipPlayer.stop()
            else clipPlayer.play(
                t, note.clipStartMs, note.clipDurationMs)
        } else if (isCurrent) acts.togglePlayer()
        else acts.playQueue(listOf(t), 0)
    }
    val lyricPosMs = if (hasClip) clipPlayer.positionMs
        else actions?.playerPositionMs ?: 0L
    val activeLyricIdx = lyricLines.indexOfLast {
        it.first <= lyricPosMs
    }
    ModalBottomSheet(
        onDismissRequest = onDismiss, sheetState = sheetState,
        containerColor = ThemisAppearance.fill(Color.Black,
            alpha = 0.94f, lighten = 0.06f),
        contentColor = Color.White,
        modifier = Modifier.testTag("note_card_sheet"),
    ) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding()
            .padding(horizontal = 20.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            Row(Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically) {
                NoteAvatar(note.picture, note.displayName, size = 44)
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text(note.displayName, color = Color.White,
                        fontSize = 17.sp, fontWeight = FontWeight.Medium,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (note.handle.isNotBlank())
                        Text("@${note.handle}", color = Dim,
                            fontSize = 13.sp, maxLines = 1,
                            overflow = TextOverflow.Ellipsis)
                }
                TextButton(onClick = onDismiss,
                    modifier = Modifier.testTag("note_card_done")) {
                    Text("Done", color = Color.White,
                        fontWeight = FontWeight.Medium)
                }
            }
            Spacer(Modifier.height(18.dp))
            Box(Modifier.fillMaxWidth().aspectRatio(1f)
                .clip(RoundedCornerShape(18.dp)).background(Card)
                .pointerInput(track?.videoId) {
                    detectTapGestures(
                        onTap = { togglePlay() },
                        onDoubleTap = {
                            burst = true
                            haptics.performHapticFeedback(
                                HapticFeedbackType.LongPress)
                            if (!noteLiked) toggleNoteLike()
                        },
                    )
                }
                .testTag("note_card_artwork")) {
                if (!note.thumbnail.isNullOrBlank() ||
                    track?.art(720) != null) {
                    Cover(track?.art(720) ?: note.thumbnail,
                        Modifier.fillMaxSize(), radius = 18,
                        desc = note.bubbleTitle)
                } else {
                    Box(Modifier.fillMaxSize(), Alignment.Center) {
                        Icon(KubaiIcons.Music, null, tint = Dim,
                            modifier = Modifier.size(64.dp))
                    }
                }
                if (burst) Box(Modifier.fillMaxSize(),
                    Alignment.Center) {
                    Icon(KubaiIcons.HeartFilled, null,
                        tint = Color.White,
                        modifier = Modifier.size(84.dp)
                            .testTag("note_card_burst"))
                }
            }
            Spacer(Modifier.height(18.dp))
            Text(if (note.isSong) note.bubbleTitle else note.noteText,
                color = Color.White, fontSize = 22.sp,
                fontWeight = FontWeight.Bold, maxLines = 2,
                overflow = TextOverflow.Ellipsis)
            if (note.isSong && note.artist.isNotBlank()) {
                Spacer(Modifier.height(3.dp))
                Text(note.artist, color = Dim, fontSize = 16.sp,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (hasClip) {
                Spacer(Modifier.height(6.dp))
                Text("Clip ${fmtTime(note.clipStartMs)} · " +
                    "${note.clipDurationMs / 1000}s",
                    color = Dim, fontSize = 13.sp,
                    modifier = Modifier.testTag("note_clip_label"))
            }
            // Lyrics BENEATH title/artist (never on the art),
            // synced: active line white bold, next line dim.
            if (lyricLines.isNotEmpty()) {
                Spacer(Modifier.height(12.dp))
                val idx = activeLyricIdx.coerceAtLeast(0)
                Text(lyricLines[idx].second, color = Color.White,
                    fontSize = 16.sp, fontWeight = FontWeight.Bold,
                    maxLines = 2, overflow = TextOverflow.Ellipsis,
                    textAlign = androidx.compose.ui.text.style
                        .TextAlign.Center,
                    modifier = Modifier.testTag("note_lyrics_beneath"))
                lyricLines.getOrNull(idx + 1)?.let { next ->
                    Spacer(Modifier.height(3.dp))
                    Text(next.second, color = Dim, fontSize = 14.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        textAlign = androidx.compose.ui.text.style
                            .TextAlign.Center)
                }
            } else if (!plainLyrics.isNullOrBlank()) {
                Spacer(Modifier.height(12.dp))
                Text(plainLyrics!!, color = Dim, fontSize = 14.sp,
                    maxLines = 2, overflow = TextOverflow.Ellipsis,
                    textAlign = androidx.compose.ui.text.style
                        .TextAlign.Center,
                    modifier = Modifier.testTag("note_lyrics_beneath"))
            }
            if (note.isSong) {
                Spacer(Modifier.height(18.dp))
                Row(verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement =
                        Arrangement.spacedBy(14.dp)) {
                    Box(Modifier.clip(RoundedCornerShape(99.dp))
                        .background(Color.White)
                        .clickable { togglePlay() }
                        .padding(horizontal = 26.dp, vertical = 13.dp)
                        .testTag("note_card_play")) {
                        Row(verticalAlignment =
                            Alignment.CenterVertically) {
                            Icon(if (playingThis) KubaiIcons.Pause
                                 else KubaiIcons.Play,
                                if (playingThis) "Pause" else "Play",
                                tint = Color.Black,
                                modifier = Modifier.size(20.dp))
                            Spacer(Modifier.width(8.dp))
                            Text(if (playingThis) "Pause" else "Play",
                                color = Color.Black, fontSize = 16.sp,
                                fontWeight = FontWeight.Medium)
                        }
                    }
                    // Plain heart + count, no capsule/circle bg.
                    Row(verticalAlignment =
                        Alignment.CenterVertically,
                        modifier = Modifier
                            .clickable(enabled = !note.isSelf) {
                                toggleNoteLike()
                            }
                            .padding(horizontal = 8.dp,
                                vertical = 12.dp)
                            .testTag("note_card_like")) {
                        Icon(if (noteLiked)
                                 KubaiIcons.HeartFilled
                             else KubaiIcons.Heart,
                            if (noteLiked) "Unlike note"
                            else "Like note",
                            tint = Color.White,
                            modifier = Modifier.size(26.dp))
                        if (likeCount > 0) {
                            Spacer(Modifier.width(6.dp))
                            Text("$likeCount", color = Color.White,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.Medium,
                                modifier = Modifier
                                    .testTag("note_like_count"))
                        }
                    }
                }
                Spacer(Modifier.height(14.dp))
                Row(horizontalArrangement =
                    Arrangement.spacedBy(10.dp)) {
                    Box(Modifier.clip(RoundedCornerShape(99.dp))
                        .background(Highlight)
                        .clickable {
                            if (track != null)
                                actions?.playNext(track)
                        }
                        .padding(horizontal = 18.dp, vertical = 11.dp)
                        .testTag("note_card_play_next")) {
                        Text("Play next", color = Color.White,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.Medium)
                    }
                    Box(Modifier.clip(RoundedCornerShape(99.dp))
                        .background(Highlight)
                        .clickable {
                            if (track != null)
                                actions?.addToQueue(track)
                        }
                        .padding(horizontal = 18.dp, vertical = 11.dp)
                        .testTag("note_card_queue")) {
                        Text("Add to queue", color = Color.White,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.Medium)
                    }
                }
            }
            Spacer(Modifier.height(16.dp))
            when {
                onChangeSong != null -> Box(
                    Modifier.clickable { onChangeSong() }
                        .padding(horizontal = 16.dp, vertical = 12.dp)
                        .testTag("note_change_song")) {
                    Text("Change song", color = Color.White,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.Medium)
                }
                onViewProfile != null -> TextButton(
                    onClick = onViewProfile,
                    modifier = Modifier.testTag("note_card_profile")) {
                    Text("View profile", color = Color.White,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.Medium)
                }
            }
        }
        // Dock stationed on the note sheet too (neat pass).
        actions?.let { SheetDockFooter(it, onDismiss) }
    }
}

/** Notes tray: avatar + song-card bubble, yours first. A note is a
 *  shared song (Share a song…), never a thought/text note.
 *  Tap semantics (own and other alike): tapping the SONG CARD plays
 *  that song; tapping the avatar/name opens the chat (other) or the
 *  song picker to change/clear yours (own). An empty own slot opens
 *  the picker from anywhere. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NotesTray(notes: List<FriendNote>, loading: Boolean, social: SocialMe?,
              actions: Actions? = null,
              onNoteClick: ((String) -> Unit)? = null,
              onChanged: () -> Unit) {
    val scope = rememberCoroutineScope()
    var picking by remember { mutableStateOf(false) }
    var query by remember { mutableStateOf("") }
    var results by remember { mutableStateOf<List<Track>>(emptyList()) }
    var searching by remember { mutableStateOf(false) }
    var pickError by remember { mutableStateOf("") }
    var openedNote by remember { mutableStateOf<FriendNote?>(null) }
    var openedTrack by remember { mutableStateOf<Track?>(null) }
    // Bundle190 composer clip step.
    val clipPlayer = rememberNoteClipPlayer(actions)
    var pickedTrack by remember { mutableStateOf<Track?>(null) }
    var clipStartMs by remember { mutableLongStateOf(0L) }
    var clipDurationMs by remember { mutableLongStateOf(30_000L) }
    var posting by remember { mutableStateOf(false) }
    // Live now-playing is NOT your note; counting it made Clear
    // look dead (cleared set note -> playing song resurfaced).
    val mine = notes.firstOrNull { it.isSelf && it.kind != "live" }
    // Always show your slot first, even before you have a note.
    // Notes with no readable content (no song title, no real text)
    // never render a bubble; every other note shows its content.
    val visible = notes.filter { (it.isSelf && it.kind != "live") || (!it.isSelf && it.hasContent) }
    val shown = if (mine != null) visible else listOf(
        FriendNote(social?.handle ?: "", "Your note", social?.picture,
            "", "", "", "", true)
    ) + visible

    fun searchSongs(q: String) {
        if (q.isBlank()) { results = emptyList(); return }
        searching = true; pickError = ""
        scope.launch {
            runCatching { Api.search(q) }
                .onSuccess { o ->
                    results = (o.optJSONArray("results").tracks() +
                        o.optJSONArray("artist_tracks").tracks())
                        .filter { it.playable }
                        .distinctBy { it.videoId }
                }
                .onFailure { pickError = "Search failed. Try again." }
            searching = false
        }
    }

    /** Tap a song note: play it AND open its popup card, iPhone
     *  contract. Android used to just play with no popup, so
     *  there was no stop/pause, queue or like control for the
     *  preview. Text-only notes open the card without playing. */
    fun playNote(note: FriendNote) {
        val acts = actions ?: return
        openedNote = note
        openedTrack = null
        if (!note.isSong) return
        if (note.videoId.isNotBlank()) {
            val track = Track(
                id = note.videoId, videoId = note.videoId,
                title = note.title.ifBlank { note.bubbleTitle },
                artist = note.artist, thumbnail = note.thumbnail)
            openedTrack = track
            // Chosen clip: sheet clip player owns it. Old
            // no-clip note: full song on main player as before.
            if (note.clipDurationMs <= 0L)
                acts.playQueue(listOf(track), 0)
            return
        }
        // Title-only note (no video id): resolve through catalogue
        // search and play the top playable hit, like deep links.
        scope.launch {
            val hit = runCatching {
                Api.search("${note.title} ${note.artist}")
                    .optJSONArray("results").tracks()
                    .firstOrNull { it.playable }
            }.getOrNull()
            if (hit != null) {
                openedTrack = hit
                acts.playQueue(listOf(hit), 0)
            } else acts.toast(
                "Could not find ${note.bubbleTitle} on THEMIS")
        }
    }

    openedNote?.let { note ->
        SongNoteSheet(
            note = note, track = openedTrack, actions = actions,
            onChangeSong = if (note.isSelf) {
                {
                    openedNote = null
                    query = ""; results = emptyList()
                    pickedTrack = null; picking = true
                }
            } else null,
            onViewProfile = if (!note.isSelf &&
                note.handle.isNotBlank()) {
                {
                    openedNote = null
                    actions?.openDest(Dest.UserProfile(note.handle))
                }
            } else null,
            onDismiss = { openedNote = null },
        )
    }

    if (picking) {
        // Bundle190 composer sheet (neat pass): 20dp grid,
        // search plain row, clip picker under the picked song,
        // full-width white Post pill in the thumb zone above
        // the stationed dock (keyboard hides the dock).
        ModalBottomSheet(
            onDismissRequest = {
                clipPlayer.stop(); picking = false
            },
            sheetState = rememberModalBottomSheetState(
                skipPartiallyExpanded = true),
            containerColor = ThemisAppearance.fill(Color.Black,
                alpha = 0.94f, lighten = 0.06f),
            contentColor = Color.White,
            modifier = Modifier.testTag("note_composer_sheet"),
        ) {
            Column(Modifier.fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 20.dp)) {
                Row(Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically) {
                    Text("Share a song", color = Color.White,
                        fontSize = 20.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f))
                    if (mine?.isSong == true) TextButton(
                        onClick = {
                            scope.launch {
                                runCatching { Api.clearNote() }
                                    .onSuccess {
                                        picking = false; onChanged()
                                    }
                                    .onFailure {
                                        pickError =
                                            "Could not clear your note. Try again."
                                    }
                            }
                        },
                        modifier = Modifier.testTag("note_clear")) {
                        Text("Clear", color = Dim)
                    }
                    TextButton(onClick = {
                        clipPlayer.stop(); picking = false
                    }) { Text("Cancel", color = Dim) }
                }
                Spacer(Modifier.height(12.dp))
                val picked = pickedTrack
                if (picked == null) {
                    ThemisOutlinedTextField(query, { query = it },
                        singleLine = true,
                        placeholder = { Text("Search songs…") },
                        keyboardOptions = KeyboardOptions(
                            imeAction = androidx.compose.ui.text
                                .input.ImeAction.Search),
                        keyboardActions = androidx.compose
                            .foundation.text.KeyboardActions(
                            onSearch = {
                                searchSongs(query.trim())
                            }),
                        modifier = Modifier.fillMaxWidth()
                            .testTag("note_search"))
                    Spacer(Modifier.height(8.dp))
                    PillBtn(
                        if (searching) "Searching…" else "Search",
                        active = true,
                        modifier = Modifier.testTag("note_search_go")) {
                        searchSongs(query.trim())
                    }
                    if (pickError.isNotBlank()) {
                        Spacer(Modifier.height(8.dp))
                        Text(pickError, color = Dim, fontSize = 13.sp)
                    }
                    if (results.isNotEmpty()) {
                        Spacer(Modifier.height(8.dp))
                        LazyColumn(Modifier.fillMaxWidth()
                            .height(320.dp)
                            .testTag("note_results")) {
                            items(results) { t ->
                                Row(
                                    Modifier.fillMaxWidth()
                                        .clickable {
                                            pickedTrack = t
                                            val dur =
                                                t.durationMs ?: 0L
                                            clipStartMs =
                                                if (dur > 0L)
                                                    (dur / 4)
                                                        .coerceAtMost(
                                                            45_000L)
                                                else 0L
                                            clipDurationMs = 30_000L
                                            pickError = ""
                                        }
                                        .padding(vertical = 8.dp)
                                        .testTag(
                                            "note_pick_${t.videoId}"),
                                    verticalAlignment =
                                        Alignment.CenterVertically,
                                ) {
                                    Cover(t.art(240),
                                        Modifier.size(48.dp),
                                        radius = 10, desc = t.title)
                                    Spacer(Modifier.width(12.dp))
                                    Column(Modifier.weight(1f)) {
                                        Text(t.title,
                                            color = Color.White,
                                            fontSize = 15.sp,
                                            fontWeight =
                                                FontWeight.Medium,
                                            maxLines = 1,
                                            overflow =
                                                TextOverflow.Ellipsis)
                                        Text(t.displayArtist,
                                            color = Dim,
                                            fontSize = 13.sp,
                                            maxLines = 1,
                                            overflow =
                                                TextOverflow.Ellipsis)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    Row(Modifier.fillMaxWidth(),
                        verticalAlignment =
                            Alignment.CenterVertically) {
                        Cover(picked.art(240), Modifier.size(52.dp),
                            radius = 10, desc = picked.title)
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Text(picked.title, color = Color.White,
                                fontSize = 16.sp,
                                fontWeight = FontWeight.Medium,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis)
                            Text(picked.displayArtist, color = Dim,
                                fontSize = 13.sp, maxLines = 1,
                                overflow = TextOverflow.Ellipsis)
                        }
                        TextButton(onClick = {
                            clipPlayer.stop(); pickedTrack = null
                        }, modifier = Modifier
                            .testTag("note_pick_back")) {
                            Text("Change", color = Dim)
                        }
                    }
                    Spacer(Modifier.height(16.dp))
                    NoteClipPicker(
                        track = picked,
                        clipStartMs = clipStartMs,
                        clipDurationMs = clipDurationMs,
                        onClipChange = { st, dur ->
                            clipStartMs = st; clipDurationMs = dur
                        },
                        clipPlayer = clipPlayer)
                    if (pickError.isNotBlank()) {
                        Spacer(Modifier.height(8.dp))
                        Text(pickError, color = Dim, fontSize = 13.sp)
                    }
                    Spacer(Modifier.height(16.dp))
                    Text("Visible for 24 hours.", color = Dim,
                        fontSize = 13.sp,
                        modifier = Modifier
                            .align(Alignment.CenterHorizontally))
                    Spacer(Modifier.height(10.dp))
                    Box(Modifier.fillMaxWidth()
                        .clip(RoundedCornerShape(99.dp))
                        .background(Color.White)
                        .clickable(enabled = !posting) {
                            posting = true
                            clipPlayer.stop(
                                resumePrevious = false)
                            scope.launch {
                                runCatching {
                                    Api.setNote("", picked.title,
                                        picked.displayArtist,
                                        picked.videoId ?: "",
                                        picked.art(240),
                                        clipStartMs = clipStartMs,
                                        clipDurationMs =
                                            clipDurationMs)
                                }.onSuccess {
                                    posting = false
                                    picking = false
                                    pickedTrack = null
                                    onChanged()
                                }.onFailure {
                                    posting = false
                                    pickError =
                                        "Could not post your note. Try again."
                                }
                            }
                        }
                        .padding(vertical = 15.dp)
                        .testTag("note_post"),
                        Alignment.Center) {
                        Text(if (posting) "Posting…" else "Post",
                            color = Color.Black, fontSize = 16.sp,
                            fontWeight = FontWeight.Bold)
                    }
                }
                // Bundle198: reserved space so the Post
                // button is never covered by the miniplayer
                // in the sheet dock footer below.
                Spacer(Modifier.height(
                    MiniPlayerHeight + MiniTabGap + 16.dp))
            }
            actions?.let { SheetDockFooter(it) {
                clipPlayer.stop(); picking = false
            } }
        }
    }

    if (loading && notes.isEmpty()) {
        Box(Modifier.fillMaxWidth().padding(vertical = 18.dp), Alignment.Center) {
            WavyLoader()
        }
        return
    }
    LazyRow(
        Modifier.fillMaxWidth().testTag("notes_tray"),
        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        items(shown, key = { it.handle + it.isSelf }) { note ->
            Column(
                Modifier.width(124.dp).testTag("note_${note.handle}"),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                // Song-card bubble above the avatar, B/W. Song card
                // tap = play (own + other); empty/text own slot and
                // text-only other notes keep picker/chat taps.
                Box(
                    Modifier.fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp)).background(Card)
                        
                        .clickable {
                            when {
                                note.isSong -> playNote(note)
                                note.isSelf -> {
                                    query = ""; results = emptyList()
                            pickedTrack = null; picking = true
                                }
                                else -> playNote(note)
                            }
                        }
                        .padding(horizontal = 8.dp, vertical = 6.dp)
                        .testTag(when {
                            note.isSong && note.isSelf -> "note_song_card_self"
                            note.isSong -> "note_song_card_${note.handle}"
                            note.isSelf -> "note_bubble_self"
                            else -> "note_bubble_${note.handle}"
                        }),
                ) {
                    if (note.isSong) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            if (!note.thumbnail.isNullOrBlank()) {
                                Cover(note.thumbnail, Modifier.size(30.dp),
                                    radius = 8, desc = note.bubbleTitle)
                            } else {
                                Box(
                                    Modifier.size(30.dp)
                                        .clip(RoundedCornerShape(8.dp))
                                        .background(Highlight),
                                    Alignment.Center,
                                ) {
                                    Icon(KubaiIcons.Music, null,
                                        tint = Color.White,
                                        modifier = Modifier.size(16.dp))
                                }
                            }
                            Spacer(Modifier.width(7.dp))
                            Column(Modifier.weight(1f)) {
                                // Title, else the note text riding with
                                // the song — never a blank card.
                                Text(note.bubbleTitle,
                                    color = Color.White, fontSize = 11.sp,
                                    lineHeight = 13.sp,
                                    fontWeight = FontWeight.Bold, maxLines = 1,
                                    overflow = TextOverflow.Ellipsis)
                                if (note.bubbleSub.isNotBlank())
                                    Text(note.bubbleSub, color = Dim,
                                        fontSize = 11.sp, lineHeight = 12.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis)
                            }
                            Spacer(Modifier.width(4.dp))
                            Icon(KubaiIcons.Play, "Play ${note.bubbleTitle}",
                                tint = Color.White,
                                modifier = Modifier.size(14.dp))
                        }
                    } else {
                        // Text note: show the actual words. Only your
                        // own empty slot invites sharing a song.
                        Text(
                            note.noteText.ifBlank { "Share a song…" },
                            color = if (note.noteText.isBlank()) Dim
                                    else Color.White,
                            fontSize = 11.sp, lineHeight = 14.sp,
                            fontWeight = if (note.noteText.isBlank())
                                FontWeight.Normal else FontWeight.Medium,
                            maxLines = 2, overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                Spacer(Modifier.height(7.dp))
                Column(
                    Modifier.clickable {
                        if (note.isSelf) {
                            query = ""; results = emptyList()
                    pickedTrack = null; picking = true
                        } else if (note.handle.isNotBlank()) {
                            onNoteClick?.invoke(note.handle)
                        }
                    }.testTag(if (note.isSelf) "note_avatar_self"
                              else "note_avatar_${note.handle}"),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    NoteAvatar(note.picture, note.displayName)
                    Spacer(Modifier.height(5.dp))
                    Text(if (note.isSelf) "Your note" else note.displayName,
                        color = Dim, fontSize = 11.sp, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

// ---------------------------------------------------------------- inbox / chat
// Approved mockup (mock-inbox/thread-iphone-android.png): notes tray,
// conversation rows grouped by the other handle with per-sender unread
// badges, tap into a thread — white own bubbles right, grey theirs
// left, reply quotes, song cards, pill composer + white up-arrow send.
// Text only: no call/video/voice/mic/camera anywhere.

private data class ChatConversation(
    val handle: String, val name: String, val picture: String?,
    val messages: List<ChatMessage>, val unread: Int,
) {
    val last: ChatMessage get() = messages.last()
}

private fun chatDate(ts: String): String =
    ts.take(10).takeIf { it.matches(Regex("\\d{4}-\\d{2}-\\d{2}")) } ?: ""

/** "16:11" in the raw ts -> "4:11" like the mockup (no AM/PM). */
private fun chatTime(ts: String): String {
    if (ts.length < 16) return ""
    val h = ts.substring(11, 13).toIntOrNull() ?: return ""
    val m = ts.substring(14, 16)
    val h12 = if (h % 12 == 0) 12 else h % 12
    return "$h12:$m"
}

private fun chatDayLabel(date: String): String {
    if (date.isBlank()) return ""
    val today = java.time.LocalDate.now()
    return when (date) {
        today.toString() -> "Today"
        today.minusDays(1).toString() -> "Yesterday"
        else -> {
            val months = listOf("Jan", "Feb", "Mar", "Apr", "May", "Jun",
                "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")
            val y = date.substring(0, 4); val mo = date.substring(5, 7).toIntOrNull() ?: 1
            val d = date.substring(8, 10).toIntOrNull() ?: 1
            if (y == today.year.toString()) "$d ${months[(mo - 1).coerceIn(0, 11)]}"
            else "$d ${months[(mo - 1).coerceIn(0, 11)]} $y"
        }
    }
}

private fun chatRowTime(ts: String): String = when (chatDayLabel(chatDate(ts))) {
    "Today" -> chatTime(ts)
    else -> chatDayLabel(chatDate(ts))
}

private fun chatPreview(msg: ChatMessage, isSelf: Boolean): String {
    val body = msg.text.ifBlank {
        if (msg.isSong) "\u266A ${msg.songTitle}" +
            if (msg.songArtist.isNotBlank()) " \u00B7 ${msg.songArtist}" else ""
        else ""
    }
    return if (isSelf) "You: $body" else body
}

/** Proof-only demo thread (chat_proof_demo intent extra, same pattern
 *  as splash_proof_progress / force_social_hidden): the approved
 *  mockup's conversations, labelled (demo), so CI screenshots show
 *  inbox + thread even when the test account has no directed chats.
 *  Normal launches never set the extra and never see this data. */
private fun demoChatMessages(): List<ChatMessage> {
    val today = java.time.LocalDate.now().toString()
    val yday = java.time.LocalDate.now().minusDays(1).toString()
    fun m(from: String, to: String, text: String, ts: String,
          name: String = "", replyText: String = "", replyFrom: String = "",
          replyName: String = "", songTitle: String = "",
          songArtist: String = "", songVideoId: String = "") = ChatMessage(
        from = from, text = text, ts = ts, to = to, displayName = name,
        replyToText = replyText, replyToFrom = replyFrom,
        replyToDisplayName = replyName,
        songTitle = songTitle, songArtist = songArtist,
        songVideoId = songVideoId)
    return listOf(
        m("themisdemo3", "you", "Beautiful", "${yday}T18:02:00", "Zainab (demo)"),
        m("you", "themisdemo3", "that run at the end", "${yday}T18:04:00"),
        m("themisdemo4", "you", "Mine on repeat", "${yday}T17:40:00", "Kelechi (demo)"),
        m("themisdemo2", "you", "first text", "${today}T16:09:00", "Tunde (demo)"),
        m("themisdemo2", "you", "second text", "${today}T16:10:00", "Tunde (demo)"),
        m("themisdemo1", "you", "hey, this is Amara \u2014 chat look test",
            "${today}T16:11:00", "Amara (demo)"),
        m("themisdemo1", "you", "new text, badge check", "${today}T16:11:00",
            "Amara (demo)"),
        m("you", "themisdemo1", "looks clean now", "${today}T16:12:00",
            replyText = "new text, badge check", replyFrom = "themisdemo1",
            replyName = "Amara"),
        m("themisdemo1", "you", "send me that Tems song", "${today}T16:12:00",
            "Amara (demo)"),
        m("themisdemo1", "you", "", "${today}T16:12:00", "Amara (demo)",
            songTitle = "Mine", songArtist = "Tems", songVideoId = "demo-song-1"),
        m("you", "themisdemo1", "on repeat", "${today}T16:13:00"),
    )
}

private fun demoChatNotes(social: SocialMe?): List<FriendNote> = listOf(
    FriendNote(social?.handle ?: "you", "Your note", social?.picture,
        "", "Essence", "Wizkid", "demo-song-own", true),
    FriendNote("themisdemo1", "Amara", null, "", "Mine", "Tems",
        "demo-song-1", false),
    FriendNote("themisdemo2", "Tunde", null, "", "Calm Down", "Rema",
        "demo-song-2", false),
    FriendNote("themisdemo3", "Zainab", null, "", "Essence", "Wizkid",
        "demo-song-3", false),
    FriendNote("themisdemo4", "Kelechi", null, "", "Unavailable", "Davido",
        "demo-song-4", false),
)

@Composable
fun InboxScreen(social: SocialMe?, actions: Actions,
                initialUnreadBySender: Map<String, Int> = emptyMap(),
                demo: Boolean = false,
                onThreadOpenChanged: (Boolean) -> Unit = {}) {
    val scope = rememberCoroutineScope()
    val me = if (demo) "you" else social?.handle ?: ""
    var notes by remember { mutableStateOf<List<FriendNote>>(emptyList()) }
    var messages by remember { mutableStateOf<List<ChatMessage>>(emptyList()) }
    // Own messages shown instantly, before the server confirms.
    // Polls replace `messages` only, so a poll landing mid-send
    // can never make your own bubble vanish (it used to).
    var pending by remember { mutableStateOf<List<ChatMessage>>(emptyList()) }
    // Failed sends stay as bubbles with tap-to-retry (0.5.3);
    // they used to vanish and only restore the draft.
    var failed by remember { mutableStateOf<List<ChatMessage>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    var openHandle by remember { mutableStateOf<String?>(null) }
    var draft by remember { mutableStateOf("") }
    var replyingTo by remember { mutableStateOf<ChatMessage?>(null) }
    var sending by remember { mutableStateOf(false) }
    // Per-sender unread snapshot captured before markRead (parent
    // captures it, then marks read). Opening a thread clears its badge.
    var unreadBySender by remember {
        mutableStateOf(
            if (demo) mapOf("themisdemo1" to 2, "themisdemo2" to 2)
            else initialUnreadBySender)
    }
    LaunchedEffect(initialUnreadBySender) {
        if (!demo && initialUnreadBySender.isNotEmpty())
            unreadBySender = initialUnreadBySender
    }
    LaunchedEffect(openHandle) { onThreadOpenChanged(openHandle != null) }
    // Push tap named a chat: open that thread once inbox composes.
    LaunchedEffect(Unit) {
        PushNav.pendingHandle?.let { h ->
            PushNav.pendingHandle = null
            if (h.isNotBlank()) openHandle = h
        }
    }
    BackHandler(enabled = openHandle != null) {
        openHandle = null; replyingTo = null
    }

    fun loadNotes() {
        if (demo) return
        scope.launch {
            runCatching { Api.friendNotes() }.onSuccess { notes = it }
        }
    }
    LaunchedEffect(Unit) {
        if (demo) {
            notes = demoChatNotes(social)
            messages = demoChatMessages()
            loading = false
            return@LaunchedEffect
        }
        // Fallback capture if the parent's pre-markRead snapshot came
        // back empty (e.g. its fetch flaked): only fills an empty map.
        if (unreadBySender.isEmpty()) {
            runCatching { Api.unread() }.onSuccess {
                if (it.bySender.isNotEmpty() && unreadBySender.isEmpty())
                    unreadBySender = it.bySender
            }
        }
        runCatching {
            notes = Api.friendNotes()
            messages = Api.chatMessages()
        }.onFailure { error = "Could not load your messages." }
        loading = false
        // Live sync: thread open -> 2.5s, inbox -> 5s (was 20s,
        // which read as "messages don't sync"). Pending own
        // bubbles survive every poll.
        while (true) {
            delay(if (openHandle != null) 2_500 else 5_000)
            runCatching { Api.chatMessages() }.onSuccess { messages = it }
            if (openHandle == null) loadNotes()
        }
    }

    fun openThread(handle: String) {
        openHandle = handle
        unreadBySender = unreadBySender - handle
        draft = ""; replyingTo = null
    }

    fun sendSong(track: Track) {
        val handle = openHandle ?: return
        // Bundle 184: sending clears the quote composer too
        // (text send already cleared draft + replyingTo).
        draft = ""; replyingTo = null
        val optimistic = ChatMessage(
            from = me, text = "", ts = java.time.Instant.now().toString(),
            to = handle,
            songTitle = track.title, songArtist = track.displayArtist,
            songVideoId = track.videoId ?: "",
            songThumbnail = track.art(240))
        pending = pending + optimistic
        if (demo) return
        scope.launch {
            runCatching { Api.sendChatSong(track, handle) }
                .onSuccess { resp ->
                    pending = pending - optimistic
                    val stored = resp.optJSONObject("message")
                        ?.let { ChatMessage.from(it) }
                    if (stored != null &&
                        messages.none { it.ts == stored.ts &&
                            it.from == stored.from &&
                            it.songVideoId == stored.songVideoId })
                        messages = messages + stored
                    else if (stored == null)
                        runCatching { Api.chatMessages() }
                            .onSuccess { m -> messages = m }
                }
                .onFailure {
                    pending = pending - optimistic
                    failed = failed + optimistic
                    actions.toast("Song did not send \u2014 tap it to retry")
                }
        }
    }

    fun send() {
        val handle = openHandle ?: return
        val text = draft.trim()
        if (text.isEmpty()) return
        val reply = replyingTo
        draft = ""; replyingTo = null
        // Instant bubble with a real timestamp; rapid sends queue
        // as separate pending bubbles, none blocks the composer.
        val optimistic = ChatMessage(
            from = me, text = text, ts = java.time.Instant.now().toString(),
            to = handle,
            replyToText = reply?.text ?: "",
            replyToFrom = reply?.from ?: "",
            replyToDisplayName = reply?.displayName ?: "")
        pending = pending + optimistic
        if (demo) return
        scope.launch {
            runCatching {
                Api.sendChat(text, handle.takeIf { it != "you" }, reply)
            }.onSuccess { resp ->
                pending = pending - optimistic
                val stored = resp.optJSONObject("message")
                    ?.let { ChatMessage.from(it) }
                if (stored != null &&
                    messages.none { it.ts == stored.ts &&
                        it.from == stored.from && it.text == stored.text })
                    messages = messages + stored
                else if (stored == null)
                    runCatching { Api.chatMessages() }
                        .onSuccess { m -> messages = m }
            }.onFailure {
                pending = pending - optimistic
                failed = failed + optimistic
                actions.toast("Message did not send \u2014 tap it to retry")
            }
        }
    }

    fun retryFailed(msg: ChatMessage) {
        failed = failed - msg
        if (msg.isSong) {
            // Rebuild the shared track from the bubble itself.
            val track = Track(id = msg.songVideoId,
                videoId = msg.songVideoId.ifBlank { null },
                title = msg.songTitle, artist = msg.songArtist,
                thumbnail = msg.songThumbnail)
            val keep = openHandle
            openHandle = msg.to
            sendSong(track)
            openHandle = keep
        } else {
            val optimistic = msg.copy(
                ts = java.time.Instant.now().toString())
            pending = pending + optimistic
            if (demo) return
            scope.launch {
                runCatching {
                    Api.sendChat(msg.text,
                        msg.to.takeIf { it != "you" }, null)
                }.onSuccess { resp ->
                    pending = pending - optimistic
                    val stored = resp.optJSONObject("message")
                        ?.let { ChatMessage.from(it) }
                    if (stored != null &&
                        messages.none { it.ts == stored.ts &&
                            it.from == stored.from &&
                            it.text == stored.text })
                        messages = messages + stored
                    else if (stored == null)
                        runCatching { Api.chatMessages() }
                            .onSuccess { m -> messages = m }
                }.onFailure {
                    pending = pending - optimistic
                    failed = failed + optimistic
                    actions.toast(
                        "Message did not send \u2014 tap it to retry")
                }
            }
        }
    }

    // Group by the other handle. Own legacy messages with no recipient
    // (pre-directed room posts) group under "you" rather than vanishing.
    val conversations = remember(messages, pending, failed, notes,
            social, unreadBySender) {
        val groups = linkedMapOf<String, MutableList<ChatMessage>>()
        for (msg in (messages + pending + failed).sortedBy { it.ts }) {
            val other = when {
                msg.from == me -> msg.to.ifBlank { "you" }
                msg.from.isNotBlank() -> msg.from
                else -> "unknown"
            }
            groups.getOrPut(other) { mutableListOf() } += msg
        }
        groups.entries.map { (handle, msgs) ->
            val incoming = msgs.lastOrNull { it.from == handle }
            val note = notes.firstOrNull { it.handle == handle }
            val person = social?.followingItems?.firstOrNull { it.handle == handle }
            ChatConversation(
                handle = handle,
                name = when {
                    handle == "you" -> "You"
                    !incoming?.displayName.isNullOrBlank() -> incoming!!.displayName
                    note != null -> note.displayName
                    person != null -> person.name
                    else -> handle
                },
                picture = incoming?.picture ?: note?.picture ?: person?.picture
                    ?: if (handle == "you") social?.picture else null,
                messages = msgs,
                unread = unreadBySender[handle] ?: 0,
            )
        }.sortedByDescending { it.last.ts }
    }

    val open = conversations.firstOrNull { it.handle == openHandle }
        ?: openHandle?.let { handle ->
            // Thread opened from a note before any message exists.
            val note = notes.firstOrNull { it.handle == handle }
            ChatConversation(handle, note?.displayName ?: handle,
                note?.picture, emptyList(), 0)
        }
    if (open != null) {
        ChatThread(
            conversation = open, me = me, actions = actions,
            draft = draft, onDraft = { draft = it.take(500) },
            replyingTo = replyingTo,
            onReply = { replyingTo = it },
            onClearReply = { replyingTo = null },
            sending = sending, onSend = { send() },
            onSendSong = { sendSong(it) },
            failedKeys = failed.map {
                it.ts + "|" + it.text + "|" + it.songVideoId
            }.toSet(),
            onRetry = { retryFailed(it) },
            onBack = { openHandle = null; replyingTo = null },
        )
        return
    }

    Column(Modifier.fillMaxSize().background(Color.Black).testTag("inbox_screen")) {
        // Bundle187 (Excel): bell on its OWN row top-left above
        // the Messages title (was same line as the title).
        Column(Modifier.fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 14.dp)) {
            Box {
                SolidCircleButton(KubaiIcons.Bell, "Notifications",
                    size = 44, iconSize = 20,
                    modifier = Modifier.testTag("inbox_bell")) {
                    actions.openDest(Dest.Notifications)
                }
                if (NotificationCentre.extraBadge > 0) {
                    Text(
                        if (NotificationCentre.extraBadge > 99) "99+"
                        else "${NotificationCentre.extraBadge}",
                        color = Color.Black, fontSize = 10.sp,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier.align(Alignment.TopEnd)
                            .offset(x = 4.dp, y = (-4).dp)
                            .clip(RoundedCornerShape(99.dp))
                            .background(Color.White)
                            .padding(horizontal = 5.dp, vertical = 2.dp))
                }
            }
            Spacer(Modifier.height(10.dp))
            Text("Messages", color = Color.White, fontSize = 32.sp,
                lineHeight = 36.sp, fontWeight = FontWeight.Bold,
                letterSpacing = (-0.5).sp, maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.testTag("inbox_title"))
        }
        NotesTray(notes, loading, social, actions = actions,
            onNoteClick = { openThread(it) }) { loadNotes() }
        Spacer(Modifier.height(8.dp))
        Box(Modifier.fillMaxWidth().height(1.dp).background(Color(0xFF242424)))
        when {
            loading -> Box(Modifier.weight(1f).fillMaxWidth(), Alignment.Center) {
                WavyLoader()
            }
            error.isNotBlank() && messages.isEmpty() ->
                Box(Modifier.weight(1f).fillMaxWidth().padding(24.dp), Alignment.Center) {
                    Text(error, color = Dim, fontSize = 14.sp)
                }
            conversations.isEmpty() ->
                Box(Modifier.weight(1f).fillMaxWidth().padding(24.dp), Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text("No messages yet.", color = Color.White, fontSize = 15.sp,
                            fontWeight = FontWeight.Medium)
                        Spacer(Modifier.height(4.dp))
                        Text("Tap a note to play their song, or their photo to chat.",
                            color = Dim, fontSize = 13.sp)
                    }
                }
            else -> LazyColumn(
                Modifier.weight(1f).fillMaxWidth().testTag("inbox_conversations"),
                contentPadding = PaddingValues(vertical = 6.dp),
            ) {
                items(conversations, key = { it.handle }) { conv ->
                    Row(
                        Modifier.fillMaxWidth()
                            .clickable { openThread(conv.handle) }
                            .padding(horizontal = 16.dp, vertical = 10.dp)
                            .testTag("conversation_${conv.handle}"),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        NoteAvatar(conv.picture, conv.name, size = 56)
                        Spacer(Modifier.width(14.dp))
                        Column(Modifier.weight(1f)) {
                            Text(conv.name, color = Color.White, fontSize = 17.sp,
                                fontWeight = FontWeight.Bold, maxLines = 1,
                                overflow = TextOverflow.Ellipsis)
                            Spacer(Modifier.height(2.dp))
                            Text(
                                chatPreview(conv.last, conv.last.from == me),
                                color = if (conv.unread > 0) Color.White else Dim,
                                fontSize = 14.sp, maxLines = 1,
                                fontWeight = if (conv.unread > 0)
                                    FontWeight.Medium else FontWeight.Normal,
                                overflow = TextOverflow.Ellipsis)
                        }
                        Spacer(Modifier.width(10.dp))
                        Column(horizontalAlignment = Alignment.End) {
                            Text(chatRowTime(conv.last.ts), color = Dim,
                                fontSize = 13.sp, maxLines = 1)
                            if (conv.unread > 0) {
                                Spacer(Modifier.height(6.dp))
                                Box(
                                    Modifier.defaultMinSize(minWidth = 22.dp,
                                        minHeight = 22.dp)
                                        .clip(CircleShape).background(Color.White)
                                        .padding(horizontal = 6.dp)
                                        .testTag("unread_badge_${conv.handle}"),
                                    Alignment.Center,
                                ) {
                                    Text(
                                        if (conv.unread > 99) "99+"
                                        else conv.unread.toString(),
                                        color = Color.Black, fontSize = 12.sp,
                                        fontWeight = FontWeight.Bold, maxLines = 1)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/** Report a listener (0.5.3): reason pick + optional also-block,
 *  POST /social/report. Shared by chat thread menu, message
 *  long-press (message_id when the server sent one) and profile.
 *  Confirm is this dialog; result toasts honestly. */
@Composable
private fun ReportDialog(handle: String, messageId: String?,
                         actions: Actions, onDismiss: () -> Unit,
                         onReported: (Boolean) -> Unit = {}) {
    val scope = rememberCoroutineScope()
    var reason by remember { mutableStateOf("Spam") }
    var alsoBlock by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    AlertDialog(
        containerColor = ThemisAppearance.sheetFill(CardRaised), shape = RoundedCornerShape(20.dp),
        titleContentColor = Color.White, textContentColor = Dim,
        onDismissRequest = onDismiss,
        title = { Text("Report @$handle?") },
        text = {
            Column(Modifier.testTag("report_dialog")) {
                Text("Tell us why. They will not be told who reported them.")
                Spacer(Modifier.height(10.dp))
                for (r in listOf("Spam", "Harassment", "Hate",
                                 "Sexual content", "Other")) {
                    Row(verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.fillMaxWidth()
                            .clickable { reason = r }
                            .padding(vertical = 7.dp)
                            .testTag("report_reason_" +
                                r.lowercase().replace(" ", "_"))) {
                        Box(Modifier.size(20.dp).clip(CircleShape)
                            .border(2.dp,
                                if (reason == r) Color.White else Dim,
                                CircleShape),
                            Alignment.Center) {
                            if (reason == r) Box(
                                Modifier.size(10.dp).clip(CircleShape)
                                    .background(Color.White))
                        }
                        Spacer(Modifier.width(12.dp))
                        Text(r, color = Color.White, fontSize = 15.sp)
                    }
                }
                Spacer(Modifier.height(8.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Also block @$handle", color = Color.White,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.Medium)
                        Text("They will not be able to message you",
                            color = Dim, fontSize = 13.sp)
                    }
                    Switch(checked = alsoBlock,
                        onCheckedChange = { alsoBlock = it },
                        modifier = Modifier.testTag("report_also_block"),
                        colors = SwitchDefaults.colors(
                            checkedTrackColor = ToggleOn,
                            checkedThumbColor = Color.Black,
                            uncheckedTrackColor = Highlight,
                            uncheckedThumbColor = Dim,
                            uncheckedBorderColor = Color.Transparent))
                }
            }
        },
        confirmButton = {
            TextButton(enabled = !busy, onClick = {
                busy = true
                scope.launch {
                    runCatching {
                        Api.report(handle, messageId, reason, alsoBlock)
                    }.onSuccess {
                        actions.toast("Report sent. Thank you.")
                        onDismiss(); onReported(alsoBlock)
                    }.onFailure {
                        busy = false
                        actions.toast("Could not send report. Try again.")
                    }
                }
            }, modifier = Modifier.testTag("report_send")) {
                Text(if (busy) "Sending\u2026" else "Send report",
                    color = Color.White, fontWeight = FontWeight.Bold)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text("Cancel", color = Dim)
            }
        },
    )
}

@Composable
private fun ChatThread(
    conversation: ChatConversation, me: String, actions: Actions,
    draft: String, onDraft: (String) -> Unit,
    replyingTo: ChatMessage?, onReply: (ChatMessage) -> Unit,
    onClearReply: () -> Unit, sending: Boolean, onSend: () -> Unit,
    onSendSong: (Track) -> Unit = {},
    failedKeys: Set<String> = emptySet(),
    onRetry: (ChatMessage) -> Unit = {},
    onBack: () -> Unit,
) {
    val listState = rememberLazyListState()
    val msgs = conversation.messages
    // Keyboard up: imePadding (below) + adjustResize (manifest) shrink
    // the weight(1f) message list and lift the composer fully above
    // the keyboard; keep the newest message in view when it opens.
    val imeVisible = WindowInsets.ime.getBottom(LocalDensity.current) > 0
    LaunchedEffect(msgs.size, imeVisible) {
        if (msgs.isNotEmpty())
            runCatching { listState.scrollToItem(msgs.size - 1) }
    }
    var menuOpen by remember { mutableStateOf(false) }
    var confirmBlock by remember { mutableStateOf(false) }
    var reportOpen by remember { mutableStateOf(false) }
    var pickingSong by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    if (confirmBlock) {
        AlertDialog(
            containerColor = ThemisAppearance.sheetFill(CardRaised), shape = RoundedCornerShape(20.dp),
            titleContentColor = Color.White, textContentColor = Dim,
            onDismissRequest = { confirmBlock = false },
            title = { Text("Block @${conversation.handle}?") },
            text = { Text("They will not be able to message you. " +
                "You can unblock in Settings.") },
            confirmButton = {
                TextButton(onClick = {
                    confirmBlock = false
                    scope.launch {
                        runCatching {
                            Api.block(conversation.handle, false)
                        }.onSuccess {
                            actions.toast(
                                "Blocked @${conversation.handle}")
                            onBack()
                        }.onFailure {
                            actions.toast("Could not block. Try again.")
                        }
                    }
                }) { Text("Block", color = Color.White) }
            },
            dismissButton = {
                TextButton(onClick = { confirmBlock = false }) {
                    Text("Cancel", color = Dim)
                }
            },
        )
    }

    if (reportOpen) {
        ReportDialog(conversation.handle, null, actions,
            onDismiss = { reportOpen = false },
            onReported = { blocked -> if (blocked) onBack() })
    }
    Column(
        Modifier.fillMaxSize().background(Color.Black)
            .imePadding().testTag("thread_screen")
    ) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onBack, Modifier.testTag("thread_back")) {
                Icon(KubaiIcons.ChevronLeft, "Back", tint = Color.White,
                    modifier = Modifier.size(30.dp))
            }
            NoteAvatar(conversation.picture, conversation.name, size = 42)
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(conversation.name, color = Color.White, fontSize = 17.sp,
                    fontWeight = FontWeight.Bold, maxLines = 1,
                    overflow = TextOverflow.Ellipsis)
                Text("@${conversation.handle}", color = Dim, fontSize = 13.sp,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Box {
                IconButton(onClick = { menuOpen = true },
                    Modifier.testTag("thread_menu")) {
                    Icon(KubaiIcons.MoreHorizontal, "More", tint = Color.White,
                        modifier = Modifier.size(20.dp))
                }
                DropdownMenu(expanded = menuOpen,
                    onDismissRequest = { menuOpen = false },
                    containerColor = ThemisAppearance.menuFill(CardRaised),
                    shape = RoundedCornerShape(16.dp)) {
                    DropdownMenuItem(
                        text = { Text("View profile",
                            color = Color.White) },
                        onClick = {
                            menuOpen = false
                            actions.openDest(
                                Dest.UserProfile(conversation.handle))
                        })
                    DropdownMenuItem(
                        text = { Text(
                            "Report @${conversation.handle}",
                            color = Color.White) },
                        onClick = {
                            menuOpen = false
                            reportOpen = true
                        },
                        modifier = Modifier.testTag("thread_report"))
                    DropdownMenuItem(
                        text = { Text(
                            "Block @${conversation.handle}",
                            color = Color(0xFFFF6B6B)) },
                        onClick = {
                            menuOpen = false
                            confirmBlock = true
                        },
                        modifier = Modifier.testTag("thread_block"))
                }
            }
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(Color(0xFF242424)))

        if (msgs.isEmpty()) {
            Box(Modifier.weight(1f).fillMaxWidth().padding(24.dp), Alignment.Center) {
                Text("No messages yet. Say hello.", color = Dim, fontSize = 14.sp)
            }
        } else {
            LazyColumn(
                Modifier.weight(1f).fillMaxWidth().testTag("thread_messages"),
                state = listState,
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                itemsIndexed(msgs) { index, msg ->
                    Column {
                        val date = chatDate(msg.ts)
                        val prevDate = if (index > 0) chatDate(msgs[index - 1].ts) else ""
                        if (date.isNotBlank() && date != prevDate) {
                            Row(Modifier.fillMaxWidth().padding(vertical = 8.dp),
                                horizontalArrangement = Arrangement.Center) {
                                Box(
                                    Modifier.clip(RoundedCornerShape(99.dp))
                                        .background(Card)
                                        .padding(horizontal = 16.dp, vertical = 6.dp)
                                        .testTag("thread_day_pill"),
                                ) {
                                    Text(chatDayLabel(date),
                                        color = Color(0xFFC9C9CE), fontSize = 12.sp,
                                        fontWeight = FontWeight.Medium)
                                }
                            }
                        }
                        ChatBubble(msg, isSelf = msg.from == me,
                            otherName = conversation.name, me = me,
                            actions = actions, onReply = onReply,
                            failed = (msg.ts + "|" + msg.text + "|" +
                                msg.songVideoId) in failedKeys,
                            onRetry = { onRetry(msg) })
                    }
                }
            }
        }

        if (replyingTo != null) {
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .themisSurface(RoundedCornerShape(16.dp), Card,
                        alpha = 0.72f, lighten = 0.18f)
                    .padding(horizontal = 14.dp, vertical = 10.dp)
                    .testTag("reply_quote_bar"),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(Modifier.width(3.dp).height(34.dp)
                    .clip(RoundedCornerShape(2.dp)).background(Color.White))
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        "Replying to " + when {
                            replyingTo.from == me -> "yourself"
                            replyingTo.displayName.isNotBlank() ->
                                replyingTo.displayName
                            else -> conversation.name
                        },
                        color = Color.White, fontSize = 13.sp,
                        fontWeight = FontWeight.Bold, maxLines = 1)
                    Text(
                        replyingTo.text.ifBlank {
                            if (replyingTo.isSong) "\u266A ${replyingTo.songTitle}"
                            else ""
                        },
                        color = Dim, fontSize = 13.sp, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                }
                IconButton(onClick = onClearReply, Modifier.size(32.dp)) {
                    Icon(KubaiIcons.X, "Cancel reply", tint = Dim,
                        modifier = Modifier.size(18.dp))
                }
            }
        }

        if (pickingSong) {
            ChatSongPicker(
                current = actions.currentTrack,
                onPick = { pickingSong = false; onSendSong(it) },
                onDismiss = { pickingSong = false })
        }
        Row(
            Modifier.fillMaxWidth().background(
                    ThemisAppearance.fill(Color.Black, alpha = 0.88f,
                        lighten = 0.10f))
                .navigationBarsPadding()
                .padding(horizontal = 16.dp, vertical = 10.dp)
                .testTag("thread_composer"),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            // Share a song into this thread (card, like +
            // double-tap-to-like), same as iPhone's composer.
            Box(
                Modifier.size(52.dp).clip(CircleShape)
                    .themisSurface(CircleShape, Card, alpha = 0.62f,
                        lighten = 0.22f,
                        classicBorder = Color(0xFF2A2A2E))
                    .clickable { pickingSong = true }
                    .testTag("thread_share_song"),
                Alignment.Center,
            ) {
                Icon(KubaiIcons.Music, "Share a song",
                    tint = Color.White, modifier = Modifier.size(24.dp))
            }
            Spacer(Modifier.width(10.dp))
            Box(
                Modifier.weight(1f).clip(RoundedCornerShape(26.dp))
                    .themisSurface(RoundedCornerShape(26.dp), Card,
                        alpha = 0.62f, lighten = 0.22f,
                        classicBorder = Color(0xFF2A2A2E))
                    .padding(horizontal = 18.dp, vertical = 15.dp),
            ) {
                if (draft.isEmpty())
                    Text("Message\u2026", color = Dim, fontSize = 15.sp)
                BasicTextField(
                    value = draft, onValueChange = onDraft,
                    singleLine = true,
                    textStyle = TextStyle(color = Color.White, fontSize = 15.sp,
                        fontFamily = Figtree),
                    cursorBrush = SolidColor(Color.White),
                    modifier = Modifier.fillMaxWidth().testTag("thread_field"),
                )
            }
            Spacer(Modifier.width(10.dp))
            Box(
                Modifier.size(52.dp).clip(CircleShape).background(Color.White)
                    .clickable { onSend() }.testTag("thread_send"),
                Alignment.Center,
            ) {
                Icon(KubaiIcons.ArrowUp, "Send",
                    tint = if (sending) Dim else Color.Black,
                    modifier = Modifier.size(24.dp))
            }
        }
    }
}


/** Pick a song to share into this chat: now playing, liked, or
 *  search. Tap sends the card straight into the thread. */
@Composable
private fun ChatSongPicker(current: Track?, onPick: (Track) -> Unit,
                           onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    var query by remember { mutableStateOf("") }
    var results by remember { mutableStateOf<List<Track>>(emptyList()) }
    var liked by remember { mutableStateOf<List<Track>>(emptyList()) }
    var searching by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf("") }
    LaunchedEffect(Unit) {
        runCatching { Api.likedTracks() }.onSuccess { liked = it }
    }
    fun search(q: String) {
        if (q.length < 2) { results = emptyList(); return }
        searching = true; error = ""
        scope.launch {
            runCatching { Api.search(q) }
                .onSuccess { o ->
                    if (query.trim() == q) results =
                        (o.optJSONArray("results").tracks() +
                            o.optJSONArray("artist_tracks").tracks())
                            .filter { it.playable }
                            .distinctBy { it.videoId }
                }
                .onFailure { error = "Search failed. Try again." }
            searching = false
        }
    }
    AlertDialog(containerColor = ThemisAppearance.sheetFill(CardRaised), shape = RoundedCornerShape(20.dp),
        titleContentColor = Color.White, textContentColor = Dim,
        onDismissRequest = onDismiss,
        title = { Text("Share a song") },
        text = {
            Column {
                ThemisOutlinedTextField(query, { query = it; search(it.trim()) },
                    singleLine = true,
                    placeholder = { Text("Search songs\u2026") },
                    modifier = Modifier.fillMaxWidth()
                        .testTag("share_song_search"))
                if (error.isNotBlank()) {
                    Spacer(Modifier.height(8.dp))
                    Text(error, color = Dim, fontSize = 13.sp)
                }
                Spacer(Modifier.height(8.dp))
                val shown = when {
                    query.trim().length >= 2 -> results
                    else -> listOfNotNull(current) + liked
                        .filter { it.videoId != current?.videoId }
                }
                if (searching) {
                    Box(Modifier.fillMaxWidth().height(80.dp),
                        Alignment.Center) { WavyLoader() }
                } else if (shown.isEmpty()) {
                    Text(if (query.trim().length >= 2) "No songs found."
                         else "Search for a song to share.",
                        color = Dim, fontSize = 13.sp)
                } else {
                    LazyColumn(Modifier.fillMaxWidth().height(340.dp)
                        .testTag("share_song_results")) {
                        items(shown) { t ->
                            Row(
                                Modifier.fillMaxWidth()
                                    .clickable { onPick(t) }
                                    .padding(vertical = 8.dp)
                                    .testTag("share_song_row_${t.videoId}"),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Cover(t.art(240), Modifier.size(48.dp),
                                    radius = 10, desc = t.title)
                                Spacer(Modifier.width(12.dp))
                                Column(Modifier.weight(1f)) {
                                    Text(t.title, color = Color.White,
                                        fontSize = 15.sp,
                                        fontWeight = FontWeight.Medium,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis)
                                    Text(t.displayArtist, color = Dim,
                                        fontSize = 13.sp, maxLines = 1,
                                        overflow = TextOverflow.Ellipsis)
                                }
                                Icon(KubaiIcons.Music, null, tint = Dim,
                                    modifier = Modifier.size(18.dp))
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {},
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("Cancel", color = Dim) }
        })
}

/** Send to a friend (track menu, iPhone parity): search a listener,
 *  optional note, Send. Lands in Recs AND as a song card in your
 *  chat thread with them. */
@Composable
fun SendToFriendSheet(track: Track, actions: Actions,
                      onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    var query by remember { mutableStateOf("") }
    var hits by remember { mutableStateOf<List<SocialPerson>>(emptyList()) }
    var picked by remember { mutableStateOf<SocialPerson?>(null) }
    var note by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf("") }
    AlertDialog(containerColor = ThemisAppearance.sheetFill(CardRaised), shape = RoundedCornerShape(20.dp),
        titleContentColor = Color.White, textContentColor = Dim,
        onDismissRequest = onDismiss,
        title = { Text("Send to a friend") },
        text = {
            Column {
                Text("${track.title} \u00b7 ${track.displayArtist}",
                    color = Color.White, fontSize = 14.sp,
                    fontWeight = FontWeight.Medium, maxLines = 1,
                    overflow = TextOverflow.Ellipsis)
                Spacer(Modifier.height(12.dp))
                ThemisOutlinedTextField(query, {
                    query = it
                    scope.launch {
                        hits = runCatching { Api.searchPeople(it) }
                            .getOrDefault(emptyList())
                    }
                }, singleLine = true,
                    placeholder = { Text("Search listener") },
                    modifier = Modifier.fillMaxWidth()
                        .testTag("send_friend_search"))
                hits.forEach { hit ->
                    Row(
                        Modifier.fillMaxWidth()
                            .clickable { picked = hit }
                            .padding(vertical = 8.dp)
                            .testTag("send_friend_row_${hit.handle}"),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text(hit.name, color = Color.White,
                                fontSize = 15.sp, maxLines = 1)
                            Text("@${hit.handle}", color = Dim,
                                fontSize = 13.sp, maxLines = 1)
                        }
                        if (picked?.handle == hit.handle)
                            Icon(KubaiIcons.Check, "Picked",
                                tint = Color.White,
                                modifier = Modifier.size(18.dp))
                    }
                }
                Spacer(Modifier.height(8.dp))
                ThemisOutlinedTextField(note, { note = it }, singleLine = true,
                    placeholder = { Text("Why this song? (optional)") },
                    modifier = Modifier.fillMaxWidth())
                if (error.isNotBlank()) {
                    Spacer(Modifier.height(8.dp))
                    Text(error, color = Dim, fontSize = 13.sp)
                }
            }
        },
        confirmButton = {
            TextButton(
                enabled = picked != null && !busy,
                onClick = {
                    val target = picked ?: return@TextButton
                    busy = true; error = ""
                    scope.launch {
                        runCatching {
                            Api.sendRec(track, target.handle, note)
                            // Chat card too; a chat failure must not
                            // undo the rec that already sent.
                            runCatching {
                                Api.sendChatSong(track, target.handle, note)
                            }
                        }.onSuccess {
                            actions.toast("Sent to ${target.name}")
                            onDismiss()
                        }.onFailure {
                            error = "Could not send. Try again."
                        }
                        busy = false
                    }
                },
                modifier = Modifier.testTag("send_friend_go"),
            ) {
                Text(if (busy) "Sending\u2026" else "Send",
                    color = if (picked == null) Dim else Color.White,
                    fontWeight = FontWeight.Bold)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("Cancel", color = Dim) }
        })
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ChatBubble(msg: ChatMessage, isSelf: Boolean, otherName: String,
                       me: String, actions: Actions,
                       onReply: (ChatMessage) -> Unit,
                       failed: Boolean = false,
                       onRetry: () -> Unit = {}) {
    var menuOpen by remember { mutableStateOf(false) }
    var addToPlaylist by remember { mutableStateOf(false) }
    var reportOpen by remember { mutableStateOf(false) }
    val songTrack = if (msg.isSong && msg.songVideoId.isNotBlank()) Track(
        id = msg.songVideoId, videoId = msg.songVideoId,
        title = msg.songTitle, artist = msg.songArtist,
        thumbnail = msg.songThumbnail) else null
    val songLiked = songTrack != null && songTrack.videoId in actions.likedIds
    val bubbleColor = if (isSelf) Color.White else CardRaised
    val textColor = if (isSelf) Color.Black else Color.White
    val subColor = if (isSelf) Color(0xFF55555C) else Dim
    val shape = if (isSelf) RoundedCornerShape(20.dp, 20.dp, 6.dp, 20.dp)
        else RoundedCornerShape(20.dp, 20.dp, 20.dp, 6.dp)

    var swipeX by remember(msg.ts, msg.text) { mutableStateOf(0f) }
    // iPhone Chat:1552 double-tap like: heart burst + haptic,
    // like-only (never un-like by accident).
    var burst by remember(msg.ts, msg.text) { mutableStateOf(false) }
    val haptics = LocalHapticFeedback.current
    LaunchedEffect(burst) {
        if (burst) { delay(650); burst = false }
    }
    Row(Modifier.fillMaxWidth()
        .offset { IntOffset(swipeX.toInt(), 0) }
        .pointerInput(msg.ts, msg.text) {
            val threshold = 56.dp.toPx()
            val cap = 72.dp.toPx()
            detectHorizontalDragGestures(
                onDragEnd = {
                    if (kotlin.math.abs(swipeX) > threshold)
                        onReply(msg)
                    swipeX = 0f
                },
                onDragCancel = { swipeX = 0f },
            ) { change, amount ->
                change.consume()
                swipeX = (swipeX + amount).coerceIn(-cap, cap)
            }
        },
        horizontalArrangement = if (isSelf) Arrangement.End else Arrangement.Start) {
        Column(horizontalAlignment = if (isSelf) Alignment.End else Alignment.Start) {
            Box {
                Column(
                    Modifier.widthIn(max = 320.dp).clip(shape).background(bubbleColor)
                        .combinedClickable(
                            onClick = {
                                if (songTrack != null)
                                    actions.playQueue(listOf(songTrack), 0)
                            },
                            // Double-tap a song card to like it
                            // (like only, never un-like by accident).
                            onDoubleClick = {
                                if (songTrack != null) {
                                    burst = true
                                    haptics.performHapticFeedback(
                                        HapticFeedbackType.LongPress)
                                    if (!songLiked)
                                        actions.toggleLike(songTrack)
                                }
                            },
                            onLongClick = { menuOpen = true },
                        )
                        .padding(horizontal = 15.dp, vertical = 10.dp)
                        .testTag(if (msg.isSong) "song_card" else "chat_bubble"),
                ) {
                    if (msg.replyToText.isNotBlank()) {
                        Row(
                            Modifier.height(IntrinsicSize.Min)
                                .clip(RoundedCornerShape(12.dp))
                                .background(
                                    if (isSelf) Color(0xFFE8E8EA)
                                    else Color(0xFF151517))
                                .testTag("reply_quote"),
                        ) {
                            Box(Modifier.width(3.dp).fillMaxHeight()
                                .background(textColor))
                            Column(Modifier.padding(horizontal = 10.dp,
                                vertical = 8.dp)) {
                                Text(
                                    when {
                                        msg.replyToDisplayName.isNotBlank() ->
                                            msg.replyToDisplayName
                                        msg.replyToFrom == me -> "You"
                                        msg.replyToFrom.isNotBlank() -> otherName
                                        else -> otherName
                                    },
                                    color = textColor, fontSize = 13.sp,
                                    fontWeight = FontWeight.Bold, maxLines = 1)
                                Text(msg.replyToText, color = subColor,
                                    fontSize = 13.sp, maxLines = 2,
                                    overflow = TextOverflow.Ellipsis)
                            }
                        }
                        Spacer(Modifier.height(8.dp))
                    }
                    if (msg.isSong) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            if (!msg.songThumbnail.isNullOrBlank()) {
                                Cover(msg.songThumbnail, Modifier.size(56.dp),
                                    radius = 12)
                            } else {
                                Box(
                                    Modifier.size(56.dp)
                                        .clip(RoundedCornerShape(12.dp))
                                        .background(
                                            if (isSelf) Color(0xFFE8E8EA)
                                            else Highlight),
                                    Alignment.Center,
                                ) {
                                    Icon(KubaiIcons.Music, null,
                                        tint = textColor,
                                        modifier = Modifier.size(26.dp))
                                }
                            }
                            Spacer(Modifier.width(12.dp))
                            Column(Modifier.widthIn(min = 150.dp)) {
                                Text(msg.songTitle.ifBlank { "Song" },
                                    color = textColor, fontSize = 16.sp,
                                    fontWeight = FontWeight.Bold, maxLines = 1,
                                    overflow = TextOverflow.Ellipsis)
                                if (msg.songArtist.isNotBlank())
                                    Text(msg.songArtist, color = subColor,
                                        fontSize = 13.sp, maxLines = 1,
                                        overflow = TextOverflow.Ellipsis)
                            }
                            if (songTrack != null) {
                                Spacer(Modifier.width(6.dp))
                                IconButton(
                                    onClick = { actions.toggleLike(songTrack) },
                                    modifier = Modifier.size(40.dp)
                                        .testTag("song_like"),
                                ) {
                                    Icon(
                                        if (songLiked) KubaiIcons.HeartFilled
                                        else KubaiIcons.Heart,
                                        if (songLiked) "Liked" else "Like song",
                                        tint = textColor,
                                        modifier = Modifier.size(22.dp))
                                }
                            }
                        }
                    }
                    if (msg.text.isNotBlank()) {
                        if (msg.isSong) Spacer(Modifier.height(8.dp))
                        Text(msg.text, color = textColor, fontSize = 15.sp,
                            lineHeight = 20.sp)
                    }
                }
                if (burst) Box(
                    Modifier.matchParentSize(),
                    Alignment.Center) {
                    Icon(KubaiIcons.HeartFilled, null,
                        tint = Color.White,
                        modifier = Modifier.size(44.dp)
                            .testTag("song_card_burst"))
                }
                DropdownMenu(expanded = menuOpen,
                    onDismissRequest = { menuOpen = false },
                    containerColor = ThemisAppearance
                        .menuFill(CardRaised),
                    shape = RoundedCornerShape(16.dp)) {
                    DropdownMenuItem(
                        text = { Text("Reply") },
                        onClick = { menuOpen = false; onReply(msg) })
                    if (songTrack != null) DropdownMenuItem(
                        text = { Text("Add to playlist") },
                        onClick = { menuOpen = false; addToPlaylist = true })
                    if (!isSelf) DropdownMenuItem(
                        text = { Text("Report message") },
                        onClick = { menuOpen = false; reportOpen = true },
                        modifier = Modifier.testTag("bubble_report"))
                }
                if (reportOpen) {
                    ReportDialog(msg.from,
                        msg.serverId.ifBlank { null }, actions,
                        onDismiss = { reportOpen = false })
                }
                if (addToPlaylist && songTrack != null)
                    AddToPlaylistSheet(songTrack, actions) {
                        addToPlaylist = false
                    }
            }
            if (failed) {
                Spacer(Modifier.height(3.dp))
                Text("Not sent \u00b7 Tap to retry",
                    color = Color(0xFFFF6B6B), fontSize = 12.sp,
                    fontWeight = FontWeight.Medium,
                    modifier = Modifier.clickable { onRetry() }
                        .padding(4.dp).testTag("chat_failed_retry"))
            } else {
                val time = chatTime(msg.ts)
                if (time.isNotBlank()) {
                    Spacer(Modifier.height(3.dp))
                    Text(time, color = Dim, fontSize = 11.sp)
                }
            }
        }
    }
}


/** Friend activity: friends' shared-song notes as rich rows (avatar,
 *  name, song card). Same friend + same song once. Tap a row to play,
 *  tap the avatar/name to open that friend's profile. */
@Composable
fun FriendActivity(notes: List<FriendNote>, actions: Actions,
                   onlyHandle: String? = null) {
    val rows = notes.filter {
        !it.isSelf && it.isSong &&
            (onlyHandle == null || it.handle.equals(onlyHandle, true))
    }.distinctBy { it.handle.lowercase() + "|" + it.videoId }
    if (rows.isEmpty()) return
    Column(Modifier.fillMaxWidth().testTag("friend_activity")) {
        SectionHeader(if (onlyHandle == null) "Friend activity"
                      else "Shared song")
        rows.take(10).forEach { note ->
            Row(
                Modifier.fillMaxWidth()
                    .clickable {
                        if (note.videoId.isNotBlank()) actions.playQueue(
                            listOf(Track(id = note.videoId,
                                videoId = note.videoId,
                                title = note.title, artist = note.artist,
                                thumbnail = note.thumbnail)), 0)
                    }
                    .padding(horizontal = 16.dp, vertical = 8.dp)
                    .testTag("friend_activity_${note.handle}"),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(Modifier.clickable {
                    actions.openDest(Dest.UserProfile(note.handle))
                }) { NoteAvatar(note.picture, note.displayName, size = 46) }
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text(note.displayName, color = Color.White, fontSize = 15.sp,
                        fontWeight = FontWeight.Medium, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                    Text("shared a song", color = Dim, fontSize = 12.sp,
                        maxLines = 1)
                }
                Spacer(Modifier.width(10.dp))
                Row(
                    Modifier.clip(RoundedCornerShape(14.dp)).background(Card)
                        .padding(horizontal = 8.dp, vertical = 6.dp)
                        .testTag("friend_activity_song_${note.handle}"),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (!note.thumbnail.isNullOrBlank()) {
                        Cover(note.thumbnail, Modifier.size(34.dp), radius = 9,
                            desc = note.bubbleTitle)
                    } else {
                        Box(Modifier.size(34.dp)
                            .clip(RoundedCornerShape(9.dp))
                            .background(Highlight), Alignment.Center) {
                            Icon(KubaiIcons.Music, null,
                                tint = Color.White,
                                modifier = Modifier.size(18.dp))
                        }
                    }
                    Spacer(Modifier.width(8.dp))
                    Column(Modifier.widthIn(max = 130.dp)) {
                        Text(note.bubbleTitle,
                            color = Color.White, fontSize = 13.sp,
                            fontWeight = FontWeight.Bold, maxLines = 1,
                            overflow = TextOverflow.Ellipsis)
                        if (note.bubbleSub.isNotBlank())
                            Text(note.bubbleSub, color = Dim, fontSize = 11.sp,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}

// ---------------------------------------------------------------- you / settings

@Composable
fun YouScreen(me: JSONObject, actions: Actions, social: SocialMe? = null,
              socialRevealed: Boolean = false, player: PlayerUi? = null,
              onSignOut: () -> Unit, settingsOnly: Boolean = false,
              onBack: (() -> Unit)? = null) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var displayName by remember { mutableStateOf(me.optStr("display_name")) }
    var editingName by remember { mutableStateOf(false) }
    var nameDraft by remember { mutableStateOf(displayName) }
    // Android207: public @username. /me "handle" is the source
    // of truth; social/me + cached pref are fallbacks only.
    // me "username" stays the stable sign-in identity (email)
    // and is never shown as the identity title.
    var handle by remember {
        mutableStateOf(
            me.optStr("handle").ifBlank { social?.handle.orEmpty() }
                .ifBlank {
                    ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
                        .getString(
                            "social_handle_${me.optStr("username")}",
                            null).orEmpty()
                })
    }
    var editingHandle by remember { mutableStateOf(false) }
    var handleDraft by remember { mutableStateOf(handle) }
    var handleError by remember { mutableStateOf("") }
    var handleSaving by remember { mutableStateOf(false) }
    var quality by remember { mutableStateOf(Api.quality) }
    var animated by remember { mutableStateOf(Api.animatedArt) }
    var discoverVideo by remember { mutableStateOf(Api.discoverVideo) }
    var lockArt by remember { mutableStateOf(Api.lockArtWallpaper) }
    var singVocal by remember { mutableStateOf(Api.singVocalLevel) }
    var autoMix by remember { mutableStateOf(Api.autoMixOn) }
    var djTalk by remember { mutableStateOf(Api.djTalkMode) }
    // Chart country: server override if set on the account, else the
    // auto-detected country from /charts/home.
    var countryLabel by remember {
        mutableStateOf(me.optStr("country_name")
            .takeIf { it.isNotBlank() && it != "null" }
            ?: me.optStr("country").takeIf { it != "null" } ?: "")
    }
    var pickingCountry by remember { mutableStateOf(false) }
    // Notifications row state: re-checked on resume so returning from
    // system settings flips it without a restart.
    fun notifGrantedNow() = Build.VERSION.SDK_INT < 33 ||
        ContextCompat.checkSelfPermission(ctx,
            Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
    var notifGranted by remember { mutableStateOf(notifGrantedNow()) }
    val notifPermLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission()) { notifGranted = it }
    DisposableEffect(ctx) {
        val act = ctx as? ComponentActivity
        val obs = object : DefaultLifecycleObserver {
            override fun onResume(owner: LifecycleOwner) {
                notifGranted = notifGrantedNow()
            }
        }
        act?.lifecycle?.addObserver(obs)
        onDispose { act?.lifecycle?.removeObserver(obs) }
    }
    LaunchedEffect(Unit) {
        if (countryLabel.isBlank()) {
            runCatching { Api.chartsHome() }.onSuccess {
                if (it.countryName.isNotBlank())
                    countryLabel = "${it.countryName} (auto)"
            }
        }
    }
    var history by remember { mutableStateOf<List<Pair<String, List<Track>>>>(emptyList()) }
    var friendNotes by remember { mutableStateOf<List<FriendNote>>(emptyList()) }
    var blockedHandles by remember {
        mutableStateOf<List<String>>(emptyList())
    }
    LaunchedEffect(socialRevealed) {
        if (socialRevealed) runCatching { Api.blockedHandles() }
            .onSuccess { blockedHandles = it }
    }
    LaunchedEffect(socialRevealed) {
        if (socialRevealed) runCatching { Api.friendNotes() }
            .onSuccess { friendNotes = it }
    }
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
                if (ts.isNotEmpty()) out += d.optStr("date") to ts
            }
            history = out
        }
    }

    if (editingName) {
        AlertDialog(containerColor = ThemisAppearance.sheetFill(CardRaised), shape = RoundedCornerShape(20.dp), titleContentColor = Color.White, textContentColor = Dim,
            onDismissRequest = { editingName = false },
            title = { Text("Display name") },
            text = { ThemisOutlinedTextField(nameDraft, { nameDraft = it }, singleLine = true) },
            confirmButton = {
                TextButton(onClick = {
                    editingName = false
                    scope.launch {
                        runCatching {
                            Api.patch("account", JSONObject().put("display_name", nameDraft.trim()))
                        }.onSuccess {
                                displayName = it.optStr("display_name")
                                    .ifBlank { nameDraft.trim() }
                                me.put("display_name", displayName)
                            }
                            .onFailure { actions.toast("Could not save name") }
                    }
                }) { Text("Save") }
            },
            dismissButton = { TextButton(onClick = { editingName = false }) { Text("Cancel") } },
        )
    }

    if (editingHandle) {
        AlertDialog(containerColor = ThemisAppearance.sheetFill(CardRaised), shape = RoundedCornerShape(20.dp), titleContentColor = Color.White, textContentColor = Dim,
            onDismissRequest = { if (!handleSaving) editingHandle = false },
            title = { Text("Username") },
            text = {
                Column {
                    ThemisOutlinedTextField(handleDraft,
                        { handleDraft = it; handleError = "" },
                        singleLine = true)
                    Spacer(Modifier.height(8.dp))
                    Text("Your public @username. 3-24 characters: " +
                        "letters, numbers, _ or -, starting with a " +
                        "letter or number.",
                        color = Dim, fontSize = 13.sp)
                    if (handleError.isNotBlank()) {
                        Spacer(Modifier.height(8.dp))
                        Text(handleError, color = Color(0xFFFF5C8A),
                            fontSize = 13.sp,
                            modifier = Modifier.testTag("username_error"))
                    }
                }
            },
            confirmButton = {
                TextButton(enabled = !handleSaving, onClick = {
                    val next = handleDraft.trim()
                        .removePrefix("@").lowercase()
                    if (next == handle) { editingHandle = false }
                    else {
                        handleSaving = true
                        handleError = ""
                        scope.launch {
                            runCatching {
                                Api.patch("account",
                                    JSONObject().put("handle", next))
                            }.onSuccess {
                                val saved = it.optStr("handle")
                                    .ifBlank { next }
                                handle = saved
                                me.put("handle", saved)
                                ctx.getSharedPreferences(
                                    "themis", Context.MODE_PRIVATE)
                                    .edit().putString(
                                        "social_handle_" +
                                            me.optStr("username"),
                                        saved).apply()
                                handleSaving = false
                                editingHandle = false
                                actions.toast("Username set to @$saved")
                            }.onFailure {
                                // Server detail is user-facing
                                // (taken / invalid / reserved);
                                // keep the dialog open to retry.
                                handleSaving = false
                                handleError = (it as? ApiException)
                                    ?.message?.ifBlank { null }
                                    ?: "Could not save username"
                            }
                        }
                    }
                }) { Text(if (handleSaving) "Saving…" else "Save") }
            },
            dismissButton = {
                TextButton(enabled = !handleSaving,
                    onClick = { editingHandle = false }) { Text("Cancel") }
            },
        )
    }

    if (pickingCountry) {
        val countries = listOf(
            "" to "Auto (detect my country)",
            "NG" to "Nigeria", "GH" to "Ghana", "KE" to "Kenya",
            "ZA" to "South Africa", "US" to "United States",
            "GB" to "United Kingdom", "CA" to "Canada",
            "AU" to "Australia", "DE" to "Germany", "FR" to "France",
            "BR" to "Brazil", "IN" to "India", "JM" to "Jamaica",
        )
        AlertDialog(containerColor = ThemisAppearance.sheetFill(CardRaised), shape = RoundedCornerShape(20.dp),
            titleContentColor = Color.White, textContentColor = Dim,
            onDismissRequest = { pickingCountry = false },
            title = { Text("Chart country") },
            text = {
                LazyColumn(Modifier.fillMaxWidth().height(380.dp)) {
                    items(countries) { (code, name) ->
                        Row(Modifier.fillMaxWidth()
                            .clickable {
                                pickingCountry = false
                                scope.launch {
                                    runCatching { Api.setCountry(code) }
                                        .onSuccess {
                                            countryLabel = if (code.isEmpty())
                                                "Auto" else name
                                            actions.toast(
                                                "Chart country set to " +
                                                    if (code.isEmpty()) "auto" else name)
                                        }
                                        .onFailure {
                                            actions.toast("Could not save country")
                                        }
                                }
                            }
                            .padding(horizontal = 4.dp, vertical = 13.dp)
                            .testTag("country_${code.ifEmpty { "auto" }}"),
                            verticalAlignment = Alignment.CenterVertically) {
                            Text(name, color = Color.White, fontSize = 16.sp,
                                modifier = Modifier.weight(1f))
                            if (code.isNotEmpty())
                                Text(code, color = Dim, fontSize = 13.sp,
                                    fontWeight = FontWeight.Bold)
                        }
                    }
                }
            },
            confirmButton = {},
            dismissButton = {
                TextButton(onClick = { pickingCountry = false }) { Text("Cancel") }
            },
        )
    }

    LazyColumn(Modifier.fillMaxSize()
        .testTag(if (settingsOnly) "settings_screen" else "you_screen")) {
        item {
            if (settingsOnly)
                ScreenTitle("Settings and privacy", onBack = onBack)
            else ScreenTitle("You")
        }
        // Bundle187: Settings destination shows only the Settings
        // section below (same state/toggles as You, no duplicate
        // implementation to drift).
        if (!settingsOnly) {
        // Profile bubble is Now Playing only, live with the song.
        // Notes live in the inbox, never here.
        val np = player?.current
        if (player?.playing == true && np != null) {
            item {
                Row(
                    Modifier.padding(horizontal = 16.dp, vertical = 6.dp)
                        .clip(RoundedCornerShape(16.dp)).background(Card)
                        .padding(horizontal = 14.dp, vertical = 12.dp)
                        .testTag("profile_now_playing"),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Cover(np.art(240), Modifier.size(48.dp), radius = 12,
                        desc = np.title)
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text("NOW PLAYING", color = Dim, fontSize = 11.sp,
                            fontWeight = FontWeight.Bold)
                        Text(np.title, color = Color.White, fontSize = 16.sp,
                            fontWeight = FontWeight.Medium, maxLines = 1,
                            overflow = TextOverflow.Ellipsis)
                        Text(np.displayArtist, color = Dim, fontSize = 13.sp,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    Icon(KubaiIcons.Music, null, tint = Color.White,
                        modifier = Modifier.size(20.dp))
                }
            }
        }
        item {
            Row(Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                val pic = ctx.getSharedPreferences("themis",
                        Context.MODE_PRIVATE)
                    .getString("avatar_url_" + me.optStr("username"),
                        null)
                    ?: Api.mediaUrl(me.optStr("picture").ifBlank { null })
                if (pic != null) {
                    Cover(pic, Modifier.size(64.dp)
                        .clickable { actions.openDest(Dest.Settings) }
                        .testTag("you_avatar_pic"), radius = 99,
                        border = false)
                } else {
                    Box(Modifier.size(64.dp).clip(CircleShape).background(Highlight)
                        .clickable { actions.openDest(Dest.Settings) }
                        .testTag("you_avatar_pic"),
                        Alignment.Center) {
                        Text(displayName.ifBlank { handle }
                            .ifBlank { "Listener" }
                            .take(1).uppercase().ifBlank { "T" },
                            color = Color.White, fontSize = 26.sp,
                            fontWeight = FontWeight.Bold)
                    }
                }
                Spacer(Modifier.width(16.dp))
                Column(Modifier.weight(1f)) {
                    Text(displayName.ifBlank { handle }
                            .ifBlank { "Listener" },
                        color = Color.White, fontSize = 20.sp,
                        fontWeight = FontWeight.Bold)
                    val rawHandle = handle.ifBlank { null }
                        ?: me.optStr("handle").ifBlank { null }
                        ?: social?.handle?.ifBlank { null }
                        ?: ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
                            .getString("social_handle_${me.optStr("username")}", null)
                            ?.ifBlank { null }
                        ?: me.optStr("username").substringBefore("@")
                    Text("@" + rawHandle.substringBefore("@")
                        .lowercase().filter { it.isLetterOrDigit() || it == '_' || it == '-' }
                        .ifBlank { "listener" }, color = Dim, fontSize = 13.sp)
                }
                TextButton(onClick = { nameDraft = displayName; editingName = true }) { Text("Edit") }
                // Bundle191: gear removed; avatar tap opens
                // Settings (below).
            }
        }
        if (social != null) {
            item {
                SocialCounts(
                    displayHandle = null,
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
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp)
                        .testTag("profile_social_counts"),
                )
            }
            item { FriendActivity(friendNotes, actions) }
        }
        item {
            Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp)
                .clip(RoundedCornerShape(16.dp)).background(Card)) {
                @Composable
                fun GroupRow(label: String, sub: String,
                             tag: String? = null,
                             onClick: () -> Unit) {
                    Row(Modifier.fillMaxWidth().clickable { onClick() }
                        .then(if (tag != null) Modifier.testTag(tag)
                            else Modifier)
                        .padding(horizontal = 18.dp, vertical = 16.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text(label, color = Color.White, fontSize = 16.sp,
                                fontWeight = FontWeight.Medium)
                            Text(sub, color = Dim, fontSize = 13.sp)
                        }
                        Text("›", color = Dim, fontSize = 22.sp)
                    }
                }
                if (socialRevealed) {
                    GroupRow("Messages", "Chats and shared songs",
                        tag = "you_inbox") { actions.openInbox() }
                    Box(Modifier.fillMaxWidth()
                        .padding(horizontal = 18.dp).height(1.dp)
                        .background(Hairline))
                }
                GroupRow("Notifications", "Messages, shared songs, new followers") {
                    actions.openDest(Dest.Notifications)
                }
                Box(Modifier.fillMaxWidth().padding(horizontal = 18.dp).height(1.dp)
                    .background(Hairline))
                GroupRow("Wrapped", "Daily, weekly, monthly and yearly") {
                    actions.openDest(Dest.Recap)
                }
                Box(Modifier.fillMaxWidth().padding(horizontal = 18.dp).height(1.dp)
                    .background(Hairline))
                GroupRow("Import music", "Spotify or Apple Music link") {
                    actions.openDest(Dest.Import)
                }
                Box(Modifier.fillMaxWidth().padding(horizontal = 18.dp).height(1.dp)
                    .background(Hairline))
                GroupRow("Share taste match", "Compare taste with a friend") {
                    scope.launch {
                        runCatching { Api.post("taste/link") }
                            .onSuccess {
                                val url = it.optStr("url").ifBlank { BASE }
                                shareText(ctx, "Compare taste with me on THEMIS: $url")
                            }
                            .onFailure { actions.toast("Taste link is not available right now") }
                    }
                }
                ParityDivider()
                ParityNavRow("Blend",
                    if (ThemisFlags.BLEND_ENABLED)
                        "Your Blends"
                    else "Enter a friend's code, compare taste",
                    "you_blend") {
                    actions.openDest(
                        if (ThemisFlags.BLEND_ENABLED)
                            Dest.BlendInvite() else Dest.Blend())
                }
                ParityDivider()
                ParityNavRow("Collab playlist", "Join with an invite code",
                    "you_collab") { actions.openDest(Dest.Collab()) }
                ParityDivider()
                ParityNavRow("Recommendations", "Songs friends sent you",
                    "you_recs") { actions.openDest(Dest.Recs) }
                ParityDivider()
                ParityNavRow("Privacy", "Visibility and blocked people",
                    "you_privacy") { actions.openDest(Dest.Privacy) }
                ParityDivider()
                ParityNavRow("Accounts", "Add or switch accounts",
                    "you_accounts") { actions.openDest(Dest.Accounts) }
                ParityDivider()
                ParityNavRow("Quick actions",
                    "Long-press the THEMIS icon",
                    "you_quick_actions") {
                    actions.openDest(Dest.QuickActions)
                }
            }
        }
        if (socialRevealed) {
            item { SectionHeader("Blocked") }
            item {
                Column(Modifier.padding(horizontal = 16.dp)
                    .clip(RoundedCornerShape(16.dp)).background(Card)
                    .padding(horizontal = 18.dp, vertical = 8.dp)
                    .testTag("blocked_section")) {
                    if (blockedHandles.isEmpty()) {
                        Text("Nobody blocked. Block from a chat " +
                            "or profile.", color = Dim,
                            fontSize = 14.sp,
                            modifier = Modifier.padding(vertical = 10.dp))
                    }
                    blockedHandles.forEach { handle ->
                        Row(Modifier.fillMaxWidth()
                            .padding(vertical = 8.dp),
                            verticalAlignment =
                                Alignment.CenterVertically) {
                            Text("@$handle", color = Color.White,
                                fontSize = 15.sp,
                                modifier = Modifier.weight(1f),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis)
                            TextButton(onClick = {
                                scope.launch {
                                    runCatching {
                                        Api.block(handle, true)
                                    }.onSuccess {
                                        blockedHandles = it
                                        actions.toast(
                                            "Unblocked @$handle")
                                    }.onFailure {
                                        actions.toast(
                                            "Could not unblock. " +
                                                "Try again.")
                                    }
                                }
                            }, modifier = Modifier
                                .testTag("unblock_$handle")) {
                                Text("Unblock", color = Color.White,
                                    fontWeight = FontWeight.Medium)
                            }
                        }
                    }
                }
            }
        }
        } // !settingsOnly profile sections
        if (!settingsOnly)
            item { SectionHeader("Settings", KubaiIcons.Settings) }
        item {
            Column(Modifier.padding(horizontal = 16.dp)
                .clip(RoundedCornerShape(16.dp)).background(Card)
                .padding(18.dp)) {
                // Android207: account identity rows. Display
                // name first, public @username second; the
                // sign-in email is never the shown identity.
                Row(Modifier.fillMaxWidth().padding(vertical = 6.dp)
                    .testTag("settings_display_name"),
                    verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Display name", color = Color.White,
                            fontWeight = FontWeight.Medium)
                        Text(displayName.ifBlank { "Not set" },
                            color = Dim, fontSize = 13.sp)
                    }
                    TextButton(onClick = {
                        nameDraft = displayName; editingName = true
                    }, modifier = Modifier.testTag(
                        "settings_display_name_edit")) { Text("Edit") }
                }
                Row(Modifier.fillMaxWidth().padding(vertical = 6.dp)
                    .testTag("settings_username"),
                    verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Username", color = Color.White,
                            fontWeight = FontWeight.Medium)
                        Text(if (handle.isBlank()) "Not set"
                                else "@$handle",
                            color = Dim, fontSize = 13.sp)
                    }
                    TextButton(onClick = {
                        handleDraft = handle; handleError = ""
                        editingHandle = true
                    }, modifier = Modifier.testTag(
                        "settings_username_edit")) { Text("Edit") }
                }
                Spacer(Modifier.height(12.dp))
                Row(Modifier.fillMaxWidth()
                    .clickable { actions.openDest(Dest.Privacy) }
                    .padding(vertical = 6.dp)
                    .testTag("settings_privacy"),
                    verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Privacy", color = Color.White,
                            fontWeight = FontWeight.Medium)
                        Text("Visibility and blocked people",
                            color = Dim, fontSize = 13.sp)
                    }
                    Text("\u203a", color = Dim, fontSize = 22.sp)
                }
                Spacer(Modifier.height(12.dp))
                SettingsAvatarEdit(me, actions)
                Spacer(Modifier.height(18.dp))
                // 0.5.56: no Appearance setting -- Android
                // is solid everywhere, no glass (Excel).
                Text("Audio quality", color = Color.White, fontWeight = FontWeight.Medium)
                Text("Balanced uses about half the data of High",
                    color = Dim, fontSize = 13.sp)
                Spacer(Modifier.height(8.dp))
                Row(Modifier.horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for ((value, label) in listOf(
                        "high" to "High",
                        "balanced" to "Balanced",
                        "low" to "Data saver")) {
                        FilterChip(
                            selected = quality == value,
                            onClick = { quality = value; Api.quality = value },
                            modifier = Modifier.testTag("quality_$value"),
                            label = { Text(label) },
                            colors = FilterChipDefaults.filterChipColors(
                                selectedContainerColor = ToggleOn,
                                selectedLabelColor = Color.White,
                                containerColor = ThemisAppearance.fill(
                                    Highlight, alpha = 0.66f,
                                    lighten = 0.18f),
                                labelColor = Color.White),
                            border = null,
                        )
                    }
                }
                Spacer(Modifier.height(20.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Animated covers", color = Color.White, fontWeight = FontWeight.Medium)
                        Text("Moving artwork in the player", color = Dim, fontSize = 13.sp)
                    }
                    Switch(checked = animated, onCheckedChange = {
                        animated = it; Api.animatedArt = it
                    }, colors = SwitchDefaults.colors(
                        checkedTrackColor = ToggleOn,
                        checkedThumbColor = Color.Black,
                        uncheckedTrackColor = Highlight,
                        uncheckedThumbColor = Dim,
                        uncheckedBorderColor = Color.Transparent))
                }
                Spacer(Modifier.height(20.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Full-screen lock art", color = Color.White, fontWeight = FontWeight.Medium)
                        Text("Song cover as lock wallpaper while a song is loaded, only when your own wallpaper can be saved first and restored after. On Android 13+ Android blocks saving it, so this stays off there rather than replace your wallpaper.", color = Dim, fontSize = 13.sp)
                    }
                    Switch(checked = lockArt, onCheckedChange = {
                        lockArt = it; Api.lockArtWallpaper = it
                        if (!it) LockscreenArt.restoreOriginal(
                            ctx, "toggle-off")
                    }, modifier = Modifier.testTag("settings_lock_art"),
                    colors = SwitchDefaults.colors(
                        checkedTrackColor = ToggleOn,
                        checkedThumbColor = Color.Black,
                        uncheckedTrackColor = Highlight,
                        uncheckedThumbColor = Dim,
                        uncheckedBorderColor = Color.Transparent))
                }
                Spacer(Modifier.height(20.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Discover video previews", color = Color.White, fontWeight = FontWeight.Medium)
                        Text("Muted low-res video over the cover; off in Data saver", color = Dim, fontSize = 13.sp)
                    }
                    Switch(checked = discoverVideo, onCheckedChange = {
                        discoverVideo = it; Api.discoverVideo = it
                    }, modifier = Modifier.testTag("settings_discover_video"),
                    colors = SwitchDefaults.colors(
                        checkedTrackColor = ToggleOn,
                        checkedThumbColor = Color.Black,
                        uncheckedTrackColor = Highlight,
                        uncheckedThumbColor = Dim,
                        uncheckedBorderColor = Color.Transparent))
                }
                Spacer(Modifier.height(20.dp))
                // Sing + AutoMix live in Settings (moved off the
                // player, Excel 2026-12-16).
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Sing", color = Color.White, fontWeight = FontWeight.Medium)
                        Text("Pull the centre vocal down and sing over the track",
                            color = Dim, fontSize = 13.sp)
                    }
                    Text("Vocals ${(singVocal * 100).toInt()}%", color = Color.White,
                        fontSize = 13.sp, fontWeight = FontWeight.Medium,
                        modifier = Modifier.testTag("settings_sing_level"))
                }
                Slider(value = singVocal, onValueChange = {
                    singVocal = it; Api.singVocalLevel = it
                }, valueRange = 0f..1f,
                    colors = SliderDefaults.colors(
                        thumbColor = Color.White,
                        activeTrackColor = Dim,
                        inactiveTrackColor = Highlight),
                    modifier = Modifier.testTag("settings_sing_slider"))
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    for (level in listOf(0f, 0.3f, 0.6f, 1f)) {
                        FilterChip(
                            selected = kotlin.math.abs(singVocal - level) < 0.01f,
                            onClick = { singVocal = level; Api.singVocalLevel = level },
                            label = { Text(if (level == 1f) "Off" else "${(level * 100).toInt()}%") },
                            colors = FilterChipDefaults.filterChipColors(
                                selectedContainerColor = ToggleOn,
                                selectedLabelColor = Color.White,
                                containerColor = ThemisAppearance.fill(
                                    Highlight, alpha = 0.66f,
                                    lighten = 0.18f),
                                labelColor = Color.White),
                            border = null,
                        )
                    }
                }
                Spacer(Modifier.height(20.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("AutoMix", color = Color.White, fontWeight = FontWeight.Medium)
                        Text("Blend into the next song", color = Dim, fontSize = 13.sp)
                    }
                    Switch(checked = autoMix, onCheckedChange = {
                        autoMix = it; Api.autoMixOn = it
                    }, colors = SwitchDefaults.colors(
                        checkedTrackColor = ToggleOn,
                        checkedThumbColor = Color.Black,
                        uncheckedTrackColor = Highlight,
                        uncheckedThumbColor = Dim,
                        uncheckedBorderColor = Color.Transparent),
                        modifier = Modifier.testTag("settings_automix_switch"))
                }
                var flowMixSet by remember {
                    mutableStateOf(Api.flowMixOn) }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("FlowMix", color = Color.White,
                            fontWeight = FontWeight.Medium)
                        Text("Keep the queue going with songs " +
                            "that feel the same",
                            color = Dim, fontSize = 13.sp)
                    }
                    Switch(checked = flowMixSet, onCheckedChange = {
                        flowMixSet = it; Api.flowMixOn = it
                    }, colors = SwitchDefaults.colors(
                        checkedTrackColor = ToggleOn,
                        checkedThumbColor = Color.Black,
                        uncheckedTrackColor = Highlight,
                        uncheckedThumbColor = Dim,
                        uncheckedBorderColor = Color.Transparent),
                        modifier = Modifier.testTag(
                            "settings_flowmix_switch"))
                }
                Spacer(Modifier.height(20.dp))
                // Bundle193: lyrics translation lives in
                // Settings (toggle + language), removed from
                // the player ... menu. Same prefs the lyrics
                // panel reads (lyricsTranslateOn /
                // translateLanguage).
                val lyricPrefs = remember {
                    ctx.getSharedPreferences("themis",
                        Context.MODE_PRIVATE) }
                var lyricsTranslate by remember { mutableStateOf(
                    lyricPrefs.getBoolean(
                        "lyricsTranslateOn", false)) }
                var lyricsLanguage by remember { mutableStateOf(
                    lyricPrefs.getString(
                        "translateLanguage", "English")
                        ?: "English") }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Translate lyrics",
                            color = Color.White,
                            fontWeight = FontWeight.Medium)
                        Text(if (lyricsTranslate)
                                "Show $lyricsLanguage under " +
                                    "each line"
                            else "Show a translation under " +
                                "each line",
                            color = Dim, fontSize = 13.sp)
                    }
                    Switch(checked = lyricsTranslate,
                        onCheckedChange = {
                            lyricsTranslate = it
                            lyricPrefs.edit().putBoolean(
                                "lyricsTranslateOn", it).apply()
                        }, colors = SwitchDefaults.colors(
                            checkedTrackColor = ToggleOn,
                            checkedThumbColor = Color.Black,
                            uncheckedTrackColor = Highlight,
                            uncheckedThumbColor = Dim,
                            uncheckedBorderColor =
                                Color.Transparent),
                        modifier = Modifier.testTag(
                            "settings_translate_switch"))
                }
                if (lyricsTranslate) {
                    Spacer(Modifier.height(8.dp))
                    Row(Modifier.horizontalScroll(
                            rememberScrollState())
                        .testTag("settings_languages"),
                        horizontalArrangement =
                            Arrangement.spacedBy(8.dp)) {
                        for (lang in TranslateLanguages) {
                            FilterChip(
                                selected = lyricsLanguage == lang,
                                onClick = {
                                    lyricsLanguage = lang
                                    lyricPrefs.edit().putString(
                                        "translateLanguage", lang)
                                        .apply()
                                },
                                modifier = Modifier.testTag(
                                    "settings_language_$lang"),
                                label = { Text(lang) },
                                colors =
                                    FilterChipDefaults
                                        .filterChipColors(
                                    selectedContainerColor =
                                        ToggleOn,
                                    selectedLabelColor =
                                        Color.White,
                                    containerColor =
                                        ThemisAppearance.fill(
                                            Highlight, alpha = 0.66f,
                                            lighten = 0.18f),
                                    labelColor = Color.White),
                                border = null,
                            )
                        }
                    }
                }
                if (ThemisFlags.DJ_ENABLED) {
                Spacer(Modifier.height(20.dp))
                // DJ talk amount: commentary before every mini-set
                // (Normal), every second set (Less), or never (Off).
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("DJ talk", color = Color.White, fontWeight = FontWeight.Medium)
                        Text("How often the DJ talks between sets",
                            color = Dim, fontSize = 13.sp)
                    }
                }
                Spacer(Modifier.height(8.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    for ((mode, label) in listOf(
                        "off" to "Off", "less" to "Less",
                        "normal" to "Normal")) {
                        FilterChip(
                            selected = djTalk == mode,
                            onClick = { djTalk = mode; Api.djTalkMode = mode },
                            label = { Text(label) },
                            colors = FilterChipDefaults.filterChipColors(
                                selectedContainerColor = ToggleOn,
                                selectedLabelColor = Color.White,
                                containerColor = ThemisAppearance.fill(
                                    Highlight, alpha = 0.66f,
                                    lighten = 0.18f),
                                labelColor = Color.White),
                            border = null,
                            modifier = Modifier.testTag("settings_dj_talk_$mode"),
                        )
                    }
                }
                } // DJ_ENABLED (settings DJ talk)
                ParityAudioSettings()
                // Bundle198: private session, EQ presets,
                // offline refill, diagnostics, hidden songs.
                Spacer(Modifier.height(20.dp))
                Parity198Settings(actions)
                Spacer(Modifier.height(20.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Chart country", color = Color.White,
                            fontWeight = FontWeight.Medium)
                        Text(countryLabel.ifBlank { "Auto" }, color = Dim,
                            fontSize = 13.sp,
                            modifier = Modifier.testTag("country_label"))
                    }
                    PillBtn("Change") { pickingCountry = true }
                }
                Spacer(Modifier.height(20.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Notifications", color = Color.White,
                            fontWeight = FontWeight.Medium)
                        Text(
                            if (notifGranted) "Message alerts on"
                            else "Message alerts off — tap to turn on",
                            color = Dim, fontSize = 13.sp,
                            modifier = Modifier.testTag("settings_notif_state"))
                    }
                    PillBtn(if (notifGranted) "Open" else "Turn on",
                        modifier = Modifier.testTag("settings_notif")) {
                        // Denied once: re-ask in-app while Android allows
                        // it. Permanent denial / already on: system
                        // notification settings (channel + battery hints
                        // for Infinix live there / below).
                        val act = ctx as? Activity
                        if (!notifGranted && act != null &&
                            ActivityCompat.shouldShowRequestPermissionRationale(
                                act, Manifest.permission.POST_NOTIFICATIONS)) {
                            notifPermLauncher.launch(
                                Manifest.permission.POST_NOTIFICATIONS)
                        } else runCatching {
                            ctx.startActivity(Intent(
                                android.provider.Settings
                                    .ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(android.provider.Settings
                                    .EXTRA_APP_PACKAGE, ctx.packageName))
                        }
                    }
                }
                // Playback diagnostics are debug-only (0.5.13):
                // raw device/resolve/cache text never ships in the
                // release Settings UI. Proof tests run the debug
                // APK, so their tags still exist there.
                if ((ctx.applicationInfo.flags and
                        android.content.pm.ApplicationInfo
                            .FLAG_DEBUGGABLE) != 0) {
                Spacer(Modifier.height(16.dp))
                Text("Playback diagnostics", color = Color.White,
                    fontWeight = FontWeight.Medium)
                Text("This device: ${themisDeviceLabel()} \u00b7 Android " +
                    Build.VERSION.RELEASE.orEmpty(),
                    color = Dim, fontSize = 12.sp,
                    modifier = Modifier.testTag("settings_device"))
                Text(PlaybackDiag.line(), color = Dim, fontSize = 12.sp,
                    modifier = Modifier.testTag("settings_diag"))
                }
                Spacer(Modifier.height(20.dp))
                // Label is cookie truth, recomputed every
                // recomposition: it was hardcoded "Connect YouTube"
                // so Settings said Connect while signed in.
                val ytConnected = OnDeviceResolver.hasAuthCookies()
                PillBtn(if (ytConnected) "YouTube connected" else "Connect YouTube",
                    modifier = Modifier.fillMaxWidth().testTag("connect_youtube")) {
                    actions.connectYouTube()
                }
                Text(if (ytConnected)
                        "Signed in — playback uses your account"
                    else "Sign in so playback works smoothly",
                    color = Dim, fontSize = 12.sp,
                    modifier = Modifier.testTag("youtube_connect_label"))
                Spacer(Modifier.height(10.dp))
                PillBtn("Check for update", modifier = Modifier.fillMaxWidth()) {
                    // Android204: fetch update.json + compare first;
                    // popup only when newer, never blind-download.
                    scope.launch {
                        when (UpdateCheck.check(ctx, manual = true)) {
                            UpdateCheckResult.UP_TO_DATE ->
                                actions.toast("You're up to date")
                            UpdateCheckResult.FAILED ->
                                actions.toast("Could not check for updates")
                            UpdateCheckResult.NEWER -> Unit // popup shows
                        }
                    }
                }
                Spacer(Modifier.height(10.dp))
                Text("THEMIS Android · Your chief music officer", color = Dim, fontSize = 13.sp)
                Spacer(Modifier.height(10.dp))
                Text("Support · support@playthemis.xyz", color = Color.White, fontSize = 13.sp,
                    modifier = Modifier.clickable {
                        ctx.startActivity(Intent(Intent.ACTION_SENDTO,
                            Uri.parse("mailto:support@playthemis.xyz")))
                    }.testTag("settings_support_email"))
                Spacer(Modifier.height(10.dp))
                PillBtn("Reset recommendations") {
                    scope.launch {
                        runCatching { Api.post("algorithm/reset") }
                            .onSuccess { actions.toast("Recommendations reset") }
                            .onFailure { actions.toast("Could not reset recommendations") }
                    }
                }
                Spacer(Modifier.height(12.dp))
                Text(
                    "If playback stops in the background, allow THEMIS to run " +
                        "unrestricted in your phone's battery settings (Tecno/Infinix/Xiaomi " +
                        "kill background apps aggressively).",
                    color = Dim, fontSize = 13.sp,
                )
            }
        }
        if (!settingsOnly && history.isNotEmpty()) {
            item { SectionHeader("Recently played") }
            for ((date, tracks) in history) {
                item(key = "hist-$date") {
                    Text(date, color = Dim, fontSize = 13.sp,
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
                }
                itemsIndexed(tracks.take(10)) { i, t ->
                    TrackRow(t, actions, onClick = { actions.playQueue(tracks, i) })
                }
            }
        }
        item {
            Spacer(Modifier.height(28.dp))
            PillBtn("Sign out",
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
                onSignOut()
            }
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
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 16.dp),
                )
            }
        }
        items(items, key = { it.type + ":" + it.handle }) { person ->
            Row(
                Modifier.fillMaxWidth().clickable {
                    if (person.isArtist) actions.openArtist(person.name)
                    else actions.openDest(Dest.UserProfile(person.handle))
                }.padding(horizontal = 16.dp, vertical = 8.dp)
                    .testTag("person_${person.type}_${person.handle}"),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Cover(person.picture, Modifier.size(54.dp), radius = 99, desc = person.name)
                Spacer(Modifier.width(14.dp))
                Column(Modifier.weight(1f)) {
                    Text(person.name, color = Color.White,
                        fontWeight = FontWeight.Medium, maxLines = 1,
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
    var notes by remember(handle) { mutableStateOf<List<FriendNote>>(emptyList()) }
    var following by remember(handle) { mutableStateOf<Boolean?>(null) }
    var blocked by remember(handle) { mutableStateOf<Boolean?>(null) }
    var profileMenu by remember { mutableStateOf(false) }
    var confirmBlock by remember { mutableStateOf(false) }
    var reportOpen by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(handle) {
        runCatching { Api.friendNotes() }.onSuccess { notes = it }
    }
    LaunchedEffect(handle) {
        runCatching { Api.blockedHandles() }.onSuccess { list ->
            blocked = list.any { it.equals(handle, true) }
        }
    }
    if (confirmBlock) {
        AlertDialog(
            containerColor = ThemisAppearance.sheetFill(CardRaised), shape = RoundedCornerShape(20.dp),
            titleContentColor = Color.White, textContentColor = Dim,
            onDismissRequest = { confirmBlock = false },
            title = { Text("Block @$handle?") },
            text = { Text("They will not be able to message you. " +
                "You can unblock in Settings.") },
            confirmButton = {
                TextButton(onClick = {
                    confirmBlock = false
                    scope.launch {
                        runCatching { Api.block(handle, false) }
                            .onSuccess {
                                blocked = true
                                actions.toast("Blocked @$handle")
                            }
                            .onFailure {
                                actions.toast(
                                    "Could not block. Try again.")
                            }
                    }
                }) { Text("Block", color = Color.White) }
            },
            dismissButton = {
                TextButton(onClick = { confirmBlock = false }) {
                    Text("Cancel", color = Dim)
                }
            },
        )
    }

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

    if (reportOpen) {
        ReportDialog(handle, null, actions,
            onDismiss = { reportOpen = false },
            onReported = { b -> if (b) blocked = true })
    }
    LazyColumn(Modifier.fillMaxSize().testTag("user_profile")) {
        item {
            Row(Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) {
                    ScreenTitle("Profile", onBack = onBack)
                }
                Box {
                    IconButton(onClick = { profileMenu = true },
                        Modifier.testTag("profile_menu")) {
                        Icon(KubaiIcons.MoreHorizontal, "More",
                            tint = Color.White,
                            modifier = Modifier.size(20.dp))
                    }
                    DropdownMenu(expanded = profileMenu,
                        onDismissRequest = { profileMenu = false },
                        containerColor = ThemisAppearance.menuFill(CardRaised),
                        shape = RoundedCornerShape(16.dp)) {
                        DropdownMenuItem(
                            text = { Text("Report @$handle",
                                color = Color.White) },
                            onClick = {
                                profileMenu = false
                                reportOpen = true
                            },
                            modifier = Modifier
                                .testTag("profile_report"))
                        if (blocked == true) {
                            DropdownMenuItem(
                                text = { Text("Unblock @$handle",
                                    color = Color.White) },
                                onClick = {
                                    profileMenu = false
                                    scope.launch {
                                        runCatching {
                                            Api.block(handle, true)
                                        }.onSuccess {
                                            blocked = false
                                            actions.toast(
                                                "Unblocked @$handle")
                                        }
                                    }
                                },
                                modifier = Modifier
                                    .testTag("profile_unblock"))
                        } else {
                            DropdownMenuItem(
                                text = { Text("Block @$handle",
                                    color = Color(0xFFFF6B6B)) },
                                onClick = {
                                    profileMenu = false
                                    confirmBlock = true
                                },
                                modifier = Modifier
                                    .testTag("profile_block"))
                        }
                    }
                }
            }
        }
        item { LoadingOrError(loading, error) { load() } }
        profile?.let { o ->
            val name = o.optStr("display_name").ifBlank { o.optStr("name") }
                .ifBlank { o.optStr("handle").ifBlank { handle } }
            val pic = Api.mediaUrl(
                o.optStr("picture").ifBlank { o.optStr("image") }.ifBlank { null })
            item {
                Column(
                    Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Cover(pic, Modifier.size(96.dp), radius = 99, desc = name)
                    Spacer(Modifier.height(12.dp))
                    Text(name, color = Color.White, fontSize = 22.sp,
                        fontWeight = FontWeight.Bold, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                    Spacer(Modifier.height(4.dp))
                    SocialCounts(
                        displayHandle = o.optStr("handle").ifBlank { handle },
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
                    Spacer(Modifier.height(14.dp))
                    if (blocked == true) {
                        Text("Blocked", color = Dim, fontSize = 14.sp,
                            fontWeight = FontWeight.Medium,
                            modifier = Modifier.testTag("profile_blocked"))
                        Spacer(Modifier.height(10.dp))
                        PillBtn("Unblock", active = false,
                            modifier = Modifier
                                .testTag("profile_unblock_btn")) {
                            scope.launch {
                                runCatching { Api.block(handle, true) }
                                    .onSuccess {
                                        blocked = false
                                        actions.toast(
                                            "Unblocked @$handle")
                                    }
                            }
                        }
                    } else {
                    val isFollowing = following ?: o.optBoolean(
                        "is_following", o.optBoolean("following", false))
                    PillBtn(if (isFollowing) "Following" else "Follow",
                        active = !isFollowing,
                        modifier = Modifier.testTag("user_follow_btn")) {
                        following = !isFollowing
                        scope.launch {
                            runCatching {
                                Api.post("social/follow", JSONObject()
                                    .put("handle", handle)
                                    .apply {
                                        if (isFollowing) put("unfollow", true)
                                    })
                            }.onSuccess {
                                following = it.optStr("state") != "unfollowed" &&
                                    !isFollowing
                                load()
                            }.onFailure { following = isFollowing }
                        }
                    }
                    }
                }
            }
            // Their shared-song note, rich card, tap to play.
            item { FriendActivity(notes, actions, onlyHandle = handle) }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

// ---------------------------------------------------------------- recap


/** Recap slideshow, iPhone RecapStoryView contract: full-screen
 *  status-style cards, 6 cards x 4s, progress segments fill,
 *  tap left/right to step, hold to pause, X or stepping past
 *  the last card closes. Audio: the top track previews from its
 *  best part on a SEPARATE player -- the queue is never replaced
 *  and the previous track pauses for the slideshow and resumes
 *  where it left off on close. Hold pauses the preview too. */
@Composable
fun RecapStory(data: JSONObject, periodLabel: String,
               actions: Actions, onClose: () -> Unit) {
    val ctx = LocalContext.current
    var index by remember { mutableIntStateOf(0) }
    var progress by remember { mutableStateOf(0f) }
    var paused by remember { mutableStateOf(false) }
    val cardCount = 6
    val topTracks = remember(data) {
        data.optJSONArray("top_tracks").tracks()
    }
    val topArtists = remember(data) {
        val arr = data.optJSONArray("top_artists")
        val out = mutableListOf<List<String>>()
        if (arr != null) for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            out += listOf(
                cleanArtistName(o.optStr("name")),
                o.optInt("plays").toString(),
                o.optInt("minutes").toString(),
                Api.mediaUrl(o.optStr("thumbnail")
                    .ifBlank { null }) ?: "",
            )
        }
        out
    }
    val topGenres = remember(data) {
        val arr = data.optJSONArray("top_genres")
        val out = mutableListOf<Pair<String, Int>>()
        if (arr != null) for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            out += o.optStr("label")
                .ifBlank { o.optStr("family") } to o.optInt("plays")
        }
        out
    }

    // Preview player + previous-track pause/resume.
    val wasPlaying = remember { actions.playerPlaying }
    val preview = remember { ExoPlayer.Builder(ctx).build() }
    DisposableEffect(Unit) {
        if (wasPlaying) actions.togglePlayer()
        val top = topTracks.firstOrNull()
        if (top != null && !top.videoId.isNullOrBlank()) {
            // Best part: ~30% in, clamped 20-60s on long songs
            // (catalogue duration only, never stream length).
            val durMs = top.durationMs ?: 0L
            val startMs = if (durMs > 90_000)
                (durMs * 3 / 10).coerceIn(20_000L, 60_000L) else 0L
            val local = Downloads.localFile(top.videoId)
            if (local != null) {
                preview.setMediaItem(MediaItem.Builder()
                    .setUri(Uri.fromFile(local)).build())
                preview.prepare()
                if (startMs > 0) preview.seekTo(startMs)
                preview.play()
            } else {
                // Bundle187: device-first like Discover preview;
                // proxy only if the device resolve fails.
                Thread {
                    val r = runCatching {
                        OnDeviceResolver.resolveBlocking(
                            ctx, top.videoId, Api.quality)
                    }.getOrNull()
                    android.os.Handler(
                        android.os.Looper.getMainLooper()).post {
                        if (r != null) {
                            val http =
                                DefaultHttpDataSource.Factory()
                                    .setDefaultRequestProperties(
                                        r.headers)
                            preview.setMediaSource(
                                ProgressiveMediaSource.Factory(http)
                                    .createMediaSource(
                                        MediaItem.fromUri(r.url)))
                        } else {
                            preview.setMediaItem(
                                MediaItem.Builder().setUri(Uri.parse(
                                    Api.audioUrl(top.videoId)))
                                    .build())
                        }
                        preview.prepare()
                        if (startMs > 0) preview.seekTo(startMs)
                        preview.play()
                    }
                }.apply { isDaemon = true }.start()
            }
        }
        onDispose {
            preview.stop()
            preview.release()
            // togglePlayer reads live player state; the captured
            // actions.playerPlaying snapshot never flips, so
            // gating on it would never resume.
            if (wasPlaying) actions.togglePlayer()
        }
    }
    LaunchedEffect(paused) {
        if (paused) preview.pause() else preview.play()
    }

    fun step(d: Int) {
        val next = index + d
        when {
            next < 0 -> index = 0
            next >= cardCount -> onClose()
            else -> index = next
        }
    }
    LaunchedEffect(index) {
        progress = 0f
        val steps = 80
        for (stepI in 1..steps) {
            delay(4_000L / steps)
            while (paused) delay(100)
            progress = stepI.toFloat() / steps
        }
        step(1)
    }

    Dialog(onDismissRequest = onClose,
        properties = androidx.compose.ui.window.DialogProperties(
            usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize().background(Color.Black)
            .testTag("recap_story")) {
            Column(Modifier.fillMaxSize()
                .padding(horizontal = 28.dp, vertical = 48.dp),
                verticalArrangement = Arrangement.Center) {
                when (index) {
                    0 -> {
                        Text(periodLabel.uppercase(), color = Dim,
                            fontSize = 13.sp, fontWeight = FontWeight.Bold,
                            fontFamily = FontFamily.Monospace)
                        Spacer(Modifier.height(12.dp))
                        Text("Your\nRecap", color = Color.White,
                            fontSize = 64.sp,
                            fontWeight = FontWeight.Bold,
                            lineHeight = 66.sp)
                        topGenres.firstOrNull()?.let { (label, _) ->
                            Spacer(Modifier.height(12.dp))
                            Text("It sounded like " +
                                "${label.lowercase()}.",
                                color = Color.White.copy(alpha = 0.8f),
                                fontSize = 20.sp,
                                fontWeight = FontWeight.Medium)
                        }
                    }
                    1 -> {
                        // Count finishes at 70% of the card and
                        // holds: raw-progress derivation left it
                        // still counting after advancing.
                        Text("${(data.optInt("minutes") *
                            minOf(progress / 0.7f, 1f)).toInt()}",
                            color = Color.White, fontSize = 96.sp,
                            fontWeight = FontWeight.Bold)
                        Text("minutes \u00b7 ${data.optInt("plays")} plays",
                            color = Color.White.copy(alpha = 0.8f),
                            fontSize = 20.sp,
                            fontWeight = FontWeight.Medium)
                        Spacer(Modifier.height(8.dp))
                        Text("${data.optInt("unique_artists")} artists, " +
                            "${data.optInt("unique_tracks")} tracks",
                            color = Dim, fontSize = 16.sp)
                    }
                    2 -> {
                        Text("TOP ARTIST", color = Dim, fontSize = 13.sp,
                            fontWeight = FontWeight.Bold,
                            fontFamily = FontFamily.Monospace)
                        topArtists.firstOrNull()?.let { a ->
                            Spacer(Modifier.height(16.dp))
                            Cover(a[3].ifBlank { null },
                                Modifier.size(220.dp), radius = 99,
                                desc = a[0])
                            Spacer(Modifier.height(16.dp))
                            Text(a[0], color = Color.White,
                                fontSize = 44.sp,
                                fontWeight = FontWeight.Bold)
                            Text("${a[1]} plays \u00b7 ${a[2]} min",
                                color = Color.White.copy(alpha = 0.7f),
                                fontSize = 16.sp)
                        }
                    }
                    3 -> {
                        Text("TOP 5", color = Dim, fontSize = 13.sp,
                            fontWeight = FontWeight.Bold,
                            fontFamily = FontFamily.Monospace)
                        Spacer(Modifier.height(16.dp))
                        topArtists.take(5).forEachIndexed { i, a ->
                            Row(Modifier.fillMaxWidth()
                                .padding(vertical = 6.dp),
                                verticalAlignment =
                                    Alignment.CenterVertically) {
                                Text("${i + 1}",
                                    color = Color.White
                                        .copy(alpha = 0.5f),
                                    fontSize = 20.sp)
                                Spacer(Modifier.width(14.dp))
                                Text(a[0], color = Color.White,
                                    fontSize = 24.sp,
                                    fontWeight = FontWeight.Bold,
                                    modifier = Modifier.weight(1f),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis)
                                Text(a[1],
                                    color = Color.White
                                        .copy(alpha = 0.6f),
                                    fontSize = 18.sp)
                            }
                        }
                    }
                    4 -> {
                        Text("ON REPEAT", color = Dim, fontSize = 13.sp,
                            fontWeight = FontWeight.Bold,
                            fontFamily = FontFamily.Monospace)
                        topTracks.firstOrNull()?.let { t ->
                            Spacer(Modifier.height(14.dp))
                            Text(t.title, color = Color.White,
                                fontSize = 40.sp,
                                fontWeight = FontWeight.Bold,
                                maxLines = 2)
                            Text(t.displayArtist,
                                color = Color.White.copy(alpha = 0.7f),
                                fontSize = 20.sp)
                        }
                        Spacer(Modifier.height(14.dp))
                        topGenres.take(3).forEach { (label, plays) ->
                            Row(Modifier.fillMaxWidth()
                                .padding(vertical = 4.dp)) {
                                Text(label, color = Color.White,
                                    fontSize = 18.sp,
                                    modifier = Modifier.weight(1f))
                                Text("$plays",
                                    color = Color.White
                                        .copy(alpha = 0.6f),
                                    fontSize = 18.sp)
                            }
                        }
                    }
                    else -> {
                        Text("That's\nyour sound.",
                            color = Color.White, fontSize = 52.sp,
                            fontWeight = FontWeight.Bold,
                            lineHeight = 56.sp)
                        Spacer(Modifier.height(12.dp))
                        Text("Your chief music officer.",
                            color = Color.White.copy(alpha = 0.7f),
                            fontSize = 18.sp)
                    }
                }
            }
            // Tap halves + hold-to-pause overlay.
            Box(Modifier.fillMaxSize()
                .pointerInput(Unit) {
                    // iPhone Recap:60: tap halves step, hold
                    // (0.25s) pauses -- exclusive. The old
                    // detectTapGestures(onTap + onPress) fired
                    // BOTH: releasing a hold also stepped a card.
                    awaitEachGesture {
                        val down = awaitFirstDown()
                        val up = withTimeoutOrNull(250) {
                            waitForUpOrCancellation()
                        }
                        if (up != null) {
                            step(if (down.position.x <
                                    size.width / 2) -1 else 1)
                        } else {
                            paused = true
                            waitForUpOrCancellation()
                            paused = false
                        }
                    }
                }
                .testTag("recap_story_tap"))
            Column(Modifier.fillMaxSize()) {
                Row(Modifier.fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                    horizontalArrangement =
                        Arrangement.spacedBy(6.dp)) {
                    for (i in 0 until cardCount) {
                        Box(Modifier.weight(1f).height(3.dp)
                            .clip(RoundedCornerShape(99.dp))
                            .background(Color.White
                                .copy(alpha = 0.25f))) {
                            val fill = when {
                                i < index -> 1f
                                i == index -> progress
                                else -> 0f
                            }
                            Box(Modifier.fillMaxWidth(fill)
                                .fillMaxHeight()
                                .background(Color.White))
                        }
                    }
                }
                Row(Modifier.fillMaxWidth()
                    .padding(horizontal = 16.dp)) {
                    Spacer(Modifier.weight(1f))
                    Box(Modifier.touch48()
                        .buttonSemantics("Close")
                        .clickable { onClose() }
                        .testTag("recap_story_close"),
                        Alignment.Center) {
                        Box(Modifier.size(44.dp).clip(CircleShape)
                            .background(Color.White.copy(alpha = 0.15f)),
                            Alignment.Center) {
                            Icon(KubaiIcons.X, null,
                                tint = Color.White,
                                modifier = Modifier.size(18.dp))
                        }
                    }
                }
                Spacer(Modifier.weight(1f))
                Text("THEMIS", color = Color.White.copy(alpha = 0.6f),
                    fontSize = 12.sp, fontWeight = FontWeight.Bold,
                    fontFamily = FontFamily.Monospace,
                    modifier = Modifier.align(
                        Alignment.CenterHorizontally)
                        .padding(bottom = 20.dp))
            }
        }
    }
}

@Composable
fun RecapScreen(actions: Actions, onBack: () -> Unit) {
    var data by remember { mutableStateOf<JSONObject?>(null) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    var days by remember { mutableIntStateOf(7) }
    var wrappedGradient by remember { mutableIntStateOf(0) }
    // Period name is the title on every design and in the
    // caption; it never falls back to a generic Wrapped label.
    val wrappedTitle = when (days) {
        1 -> "Daily Wrapped"
        7 -> "Weekly Wrapped"
        30 -> "Monthly Wrapped"
        365 -> "Yearly Wrapped"
        else -> "Wrapped"
    }
    // Bundle203: Wrapped carries its real dates, not only a
    // relative label (subtitle + export card read this).
    val wrappedPeriod = run {
        val fmt = java.time.format.DateTimeFormatter
            .ofPattern("d MMM yyyy", java.util.Locale.US)
        val end = java.time.LocalDate.now()
        val start = end.minusDays((days - 1).toLong())
        if (days == 1) end.format(fmt)
        else "${start.format(fmt)} \u2013 ${end.format(fmt)}"
    }
    var page by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()

    fun load(d: Int) {
        loading = true; error = ""; page = 0
        scope.launch {
            runCatching { Api.get("wrapped", mapOf("days" to d.toString())) }
                .onSuccess { data = it }
                .onFailure { error = (it as? ApiException)?.message ?: "Could not load Wrapped." }
            loading = false
        }
    }
    LaunchedEffect(days) { load(days) }

    val topArtists = remember(data) {
        val arr = data?.optJSONArray("top_artists")
        val out = mutableListOf<Triple<String, Int, List<String?>>>()
        if (arr != null) for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val thumbs = mutableListOf<String?>(
                Api.mediaUrl(o.optStr("thumbnail").ifBlank { null }))
            o.optJSONArray("thumbnails")?.let { t ->
                for (j in 0 until t.length())
                    thumbs += Api.mediaUrl(t.optStr(j).ifBlank { null })
            }
            out += Triple(cleanArtistName(o.optStr("name")), o.optInt("plays"), thumbs)
        }
        out
    }
    val topTracks = remember(data) { data?.optJSONArray("top_tracks").tracks() }
    val topGenres = remember(data) {
        val arr = data?.optJSONArray("top_genres")
        val out = mutableListOf<Pair<String, Int>>()
        if (arr != null) for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            out += o.optStr("label").ifBlank { o.optStr("family") } to o.optInt("plays")
        }
        out
    }
    val pages = 4
    var showStory by remember { mutableStateOf(false) }
    LaunchedEffect(page, data) {
        if (data != null) { delay(4500); if (page < pages - 1) page++ }
    }
    if (showStory && data != null) {
        RecapStory(data!!, wrappedPeriod, actions) {
            showStory = false
        }
    }

    LazyColumn(Modifier.fillMaxSize()) {
        item { ScreenTitle(wrappedTitle, wrappedPeriod, onBack) }
        item {
            Row(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                for (d in listOf(1, 7, 30, 90, 365)) {
                    FilterChip(selected = days == d, onClick = { days = d },
                        colors = FilterChipDefaults.filterChipColors(
                            selectedContainerColor = Color.White,
                            selectedLabelColor = Color.Black,
                            containerColor = ThemisAppearance.fill(Highlight,
                                alpha = 0.66f, lighten = 0.18f), labelColor = Color.White),
                        border = null,
                        label = { Text(when (d) {
                            1 -> "Daily"; 7 -> "Weekly"
                            30 -> "Monthly"; 365 -> "Yearly"
                            else -> "${d}d" }) })
                }
            }
            Spacer(Modifier.height(16.dp))
        }
        item { LoadingOrError(loading, error) { load(days) } }
        data?.let { o ->
            item {
                // Recap card: tap opens the full-screen story
                // slideshow, same as iPhone.
                Box(
                    Modifier.fillMaxWidth().padding(horizontal = 16.dp).aspectRatio(0.85f)
                        .clip(RoundedCornerShape(8.dp)).background(Card)
                        .clickable { showStory = true }
                        .testTag("recap_card")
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
                                    fontSize = 42.sp, fontWeight = FontWeight.Bold)
                                Spacer(Modifier.height(12.dp))
                                Text(
                                    "${o.optInt("plays")} plays · ${o.optInt("unique_tracks")} songs · " +
                                        "${o.optInt("unique_artists")} artists",
                                    color = Dim,
                                )
                            }
                            1 -> {
                                Text("Top artist", color = Dim, fontSize = 16.sp)
                                topArtists.firstOrNull()?.let { (name, plays, imgs) ->
                                    Spacer(Modifier.height(16.dp))
                                    Cover(imgs.firstOrNull(), Modifier.size(140.dp), radius = 99, desc = name,
                                        fallbacks = imgs.drop(1))
                                    Spacer(Modifier.height(16.dp))
                                    Text(name, color = Color.White, fontSize = 34.sp,
                                        fontWeight = FontWeight.Bold)
                                    Text("$plays plays", color = Dim)
                                } ?: Text("No plays yet", color = Color.White, fontSize = 28.sp)
                            }
                            2 -> {
                                Text("Top song", color = Dim, fontSize = 16.sp)
                                topTracks.firstOrNull()?.let { t ->
                                    Spacer(Modifier.height(16.dp))
Cover(t.art(720), Modifier.size(160.dp), radius = 16, desc = t.title, shadowDp = 16)
                                    Spacer(Modifier.height(16.dp))
                                    Text(t.title, color = Color.White, fontSize = 30.sp,
                                        fontWeight = FontWeight.Bold, maxLines = 2)
                                    Text(t.displayArtist, color = Dim, fontSize = 16.sp)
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
            item {
                // Wrapped export (0.5.45): gradient-first
                // designs Mesh Bloom+ / Signal Waves / Heat /
                // Liquid / Receipt / Ink, preview, then the
                // same share targets as every poster.
                val ctx = LocalContext.current
                val grad = WrappedGradients[wrappedGradient]
                Column(Modifier.padding(horizontal = 16.dp)) {
                    Text("Export $wrappedTitle",
                        color = Color.White, fontSize = 18.sp,
                        fontWeight = FontWeight.Bold)
                    Spacer(Modifier.height(12.dp))
                    Box(Modifier.fillMaxWidth().aspectRatio(1080f / 1350f)
                        .heightIn(max = 420.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(Brush.linearGradient(listOf(
                            Color(grad.first), Color(grad.second))))
                        .testTag("wrapped_export_preview")) {
                        Box(Modifier.fillMaxSize()
                            .background(Brush.verticalGradient(listOf(
                                Color.Transparent,
                                if (wrappedGradient == 4) Color.Transparent else Color.Black.copy(alpha = 0.84f)))))
                        Column(Modifier.fillMaxSize()
                            .padding(20.dp)) {
                            Text("T H E M I S", color = if (wrappedGradient == 4) Color(0xFF1A1712) else Color.White,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.Bold)
                            Spacer(Modifier.height(10.dp))
                            Text(wrappedTitle.uppercase(),
                                color = if (wrappedGradient == 4) Color(0xFF1A1712) else Color.White, fontSize = 16.sp,
                                fontWeight = FontWeight.Bold)
                            Spacer(Modifier.weight(1f))
                            Text("${o.optInt("minutes")}",
                                color = if (wrappedGradient == 4) Color(0xFF1A1712) else Color.White, fontSize = 54.sp,
                                fontWeight = FontWeight.Bold)
                            Text("minutes listened · " +
                                "${o.optInt("plays")} plays",
                                color = if (wrappedGradient == 4) Color(0xFF1A1712) else Color.White.copy(alpha = 0.85f),
                                fontSize = 14.sp)
                            topArtists.firstOrNull()?.let {
                                Spacer(Modifier.height(12.dp))
                                Text("Top artist · ${it.first}",
                                    color = Color.White,
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.Medium,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis)
                            }
                            topTracks.firstOrNull()?.let {
                                Text("Top song · ${cleanTitle(it.title)}",
                                    color = Color.White,
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.Medium,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                    Spacer(Modifier.height(12.dp))
                    Row(Modifier.horizontalScroll(
                        rememberScrollState()),
                        horizontalArrangement =
                            Arrangement.spacedBy(10.dp)) {
                        WrappedDesignNames.forEachIndexed { i, name ->
                            val pair = WrappedGradients[i]
                            Column(horizontalAlignment =
                                Alignment.CenterHorizontally) {
                                Box(Modifier.size(44.dp)
                                    .clip(CircleShape)
                                    .background(Brush.linearGradient(
                                        listOf(Color(pair.first),
                                            Color(pair.second))))
                                    .border(
                                        if (i == wrappedGradient) 2.dp
                                        else 1.dp,
                                        if (i == wrappedGradient)
                                            Color.White
                                        else Color.White.copy(
                                            alpha = 0.25f),
                                        CircleShape)
                                    .clickable {
                                        wrappedGradient = i }
                                    .testTag("wrapped_design_$i"))
                                Spacer(Modifier.height(6.dp))
                                Text(name,
                                    color = if (i == wrappedGradient)
                                        Color.White else Dim,
                                    fontSize = 11.sp,
                                    fontWeight = if (
                                        i == wrappedGradient)
                                        FontWeight.Bold
                                    else FontWeight.Normal)
                            }
                        }
                    }
                    Spacer(Modifier.height(14.dp))
                    PosterTargets(saved = false, enabled = true) { target ->
                        scope.launch {
                            val bmp = withContext(Dispatchers.IO) {
                                runCatching {
                                    val trackPlays = buildList {
                                        val arr = o.optJSONArray(
                                            "top_tracks")
                                        if (arr != null) for (
                                            j in 0 until arr.length()) {
                                            val t = arr.optJSONObject(j)
                                                ?: continue
                                            add(cleanTitle(
                                                t.optStr("title")) to
                                                t.optInt("plays"))
                                        }
                                    }
                                    renderWrappedCard(ctx, wrappedTitle,
                                        o.optInt("minutes"),
                                        o.optInt("plays"),
                                        topArtists.firstOrNull()?.first
                                            ?: "",
                                        topTracks.firstOrNull()
                                            ?.let { cleanTitle(it.title) }
                                            ?: "",
                                        wrappedGradient,
                                        periodLabel = wrappedPeriod,
                                        topArtists = topArtists.take(5)
                                            .map { it.first to it.second },
                                        topTracks = trackPlays.take(5))
                                }.getOrNull()
                            }
                            if (bmp == null) {
                                actions.toast(
                                    "Could not make that image. Try again.")
                            } else {
                                val ok = withContext(Dispatchers.IO) {
                                    sharePosterToTarget(ctx, bmp,
                                        "$wrappedTitle on THEMIS",
                                        "https://playthemis.xyz",
                                        target)
                                }
                                if (!ok) actions.toast(
                                    "Could not share that image")
                            }
                        }
                    }
                    Spacer(Modifier.height(20.dp))
                }
            }
            if (topArtists.isNotEmpty()) {
                item { SectionHeader("Top artists") }
                items(topArtists) { (name, plays, imgs) ->
                    Row(
                        Modifier.fillMaxWidth().clickable { actions.openArtist(name) }
                            .padding(horizontal = 16.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Cover(imgs.firstOrNull(), Modifier.size(54.dp), radius = 99, desc = name,
                            fallbacks = imgs.drop(1))
                        Spacer(Modifier.width(14.dp))
                        Column(Modifier.weight(1f)) {
                            Text(name, color = Color.White, fontWeight = FontWeight.Medium)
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
    val ctx = LocalContext.current
    val localRecords by LocalImports.records.collectAsState()
    var localStatus by remember { mutableStateOf("") }
    var localBusy by remember { mutableStateOf(false) }
    val localScope = rememberCoroutineScope()
    // Audio only: the picker is offered the exact audio MIME
    // types, never a wildcard. Every picked file is
    // then validated in full before it imports (LocalImport.kt).
    val localPicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        if (uris.isEmpty() || localBusy) return@rememberLauncherForActivityResult
        localBusy = true
        localStatus = "Importing…"
        localScope.launch {
            val summary = runCatching {
                LocalImports.importUris(ctx, uris)
            }.getOrNull()
            localBusy = false
            localStatus = summary?.statusLine()
                ?: "Import failed. Try again."
        }
    }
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
                    val state = o.optStr("state")
                    status = "Importing ${o.optStr("title")}: " +
                        "${o.optInt("done")}/${o.optInt("total")} " +
                        "(${o.optInt("imported")} imported)"
                    if (state != "running") {
                        status = "Done: ${o.optInt("imported")} songs imported into " +
                            o.optStr("title").ifBlank { "your library" } + "."
                        busy = false
                        return@launch
                    }
                }
            }
            busy = false
            status = "Import is still running — check your library soon."
        }
    }

    LazyColumn(Modifier.fillMaxSize()) {
        item { ScreenTitle("Import music", "From this phone, or a playlist link", onBack) }
        item { SectionHeader("From this phone") }
        item {
            Column(Modifier.padding(horizontal = 16.dp)) {
                Button(
                    onClick = {
                        if (!localBusy) localPicker.launch(
                            LocalAudioValidator.PICKER_MIME_TYPES
                                .copyOf())
                    },
                    enabled = !localBusy,
                    modifier = Modifier.fillMaxWidth().height(52.dp)
                        .testTag("local_import_button"),
                ) { Text("Choose audio files") }
                if (localStatus.isNotBlank()) {
                    Spacer(Modifier.height(14.dp))
                    Text(localStatus, color = Dim)
                }
                if (localBusy) {
                    Spacer(Modifier.height(12.dp))
                    WavyLoader()
                }
            }
        }
        if (localRecords.isEmpty()) {
            item {
                Text("No songs from this phone yet.", color = Dim,
                    modifier = Modifier.padding(
                        horizontal = 16.dp, vertical = 12.dp))
            }
        } else {
            item {
                Column(Modifier.testTag("local_import_list")) {
                    val localTracks = localRecords
                        .map { LocalImports.trackOf(it) }
                    localTracks.forEachIndexed { i, t ->
                        Row(verticalAlignment =
                                Alignment.CenterVertically) {
                            Box(Modifier.weight(1f)) {
                                TrackRow(t, actions, onClick = {
                                    actions.playQueue(localTracks, i)
                                })
                            }
                            TextButton(onClick = {
                                LocalImports.remove(t.videoId ?: "")
                                localStatus = "Removed ${t.title}."
                            }) { Text("Remove") }
                        }
                    }
                }
            }
        }
        item { SectionHeader("From a link") }
        item {
            Column(Modifier.padding(horizontal = 16.dp)) {
                ThemisOutlinedTextField(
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
                                .onSuccess { pollJob(it.optStr("job_id").ifBlank { null }) }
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
            Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                ThemisOutlinedTextField(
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
                Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
Cover(Api.mediaUrl(o.optStr("art").ifBlank { null }), Modifier.size(54.dp), radius = 12)
                Spacer(Modifier.width(14.dp))
                Column(Modifier.weight(1f)) {
                    Text(o.optStr("title"), color = Color.White, fontWeight = FontWeight.Medium,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(o.optStr("subtitle"), color = Dim, fontSize = 13.sp, maxLines = 1)
                }
                TextButton(onClick = {
                    if (busy) return@TextButton
                    busy = true; status = "Starting import…"
                    scope.launch {
                        runCatching {
                            Api.post("import/deezer", JSONObject()
                                .put("kind", o.optStr("kind").ifBlank { "playlist" })
                                .put("id", o.optStr("id"))
                                .put("name", o.optStr("title")))
                        }.onSuccess { pollJob(it.optStr("job_id").ifBlank { null }) }
                            .onFailure { busy = false; status = "Import failed." }
                    }
                }) { Text("Import") }
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

// ---------------------------------------------------------------- now playing

/** Animated cover layer for the square player stage (0.5.21
 *  cache / no-downgrade parity). Muted ExoPlayer (never requests
 *  audio focus) + PlayerView RESIZE_MODE_ZOOM centre-crop fill,
 *  bytes through MotionArtCache under the release key
 *  (artist|album|title) -- never the token URL, whose ~15-min
 *  rotation used to miss every cache and downgrade to still.
 *  Failure split (MotionArtPolicy): 404 = definitive no-art,
 *  remembered 6 h, still cover; 202 converting / 401 stale
 *  token / timeout = transient, retried 3x 5 s apart with a
 *  FRESH token URL each attempt (iOS MotionCache parity: a
 *  failed fetch is not "no animated cover"). Once a cover has
 *  played, an error never removes the layer: it recovers in
 *  place from cache/network and the still never replaces it
 *  (no downgrade). Same-album tracks share the release entry,
 *  so animated/still cannot disagree track to track. */
@Composable
private fun MotionArtLayer(track: Track, onReady: () -> Unit,
                           onStill: () -> Unit) {
    val ctx = LocalContext.current
    val key = remember(track.videoId, track.title) {
        MotionArtPolicy.key(track.displayArtist, track.album,
            track.title)
    }
    // Definitive no-art remembered: still immediately, no fetch.
    val knownNoArt = remember(key) {
        MotionArtState.memory.isNoArt(
            key, System.currentTimeMillis())
    }
    // Imported local songs show their own art only; there is
    // no server motion art to fetch for them.
    val isLocal = LocalImports.isLocal(track.videoId)
    LaunchedEffect(key) {
        if (knownNoArt || isLocal) {
            PlaybackDiag.animStill++
            PlaybackDiag.save(ctx)
            onStill()
        }
    }
    if (knownNoArt || isLocal) return
    val exo = remember(key) {
        val http = DefaultHttpDataSource.Factory()
            .setConnectTimeoutMs(8_000).setReadTimeoutMs(8_000)
        ExoPlayer.Builder(ctx)
            .setAudioAttributes(
                androidx.media3.common.AudioAttributes.Builder()
                    .setUsage(androidx.media3.common.C.USAGE_MEDIA)
                    .setContentType(
                        androidx.media3.common.C.AUDIO_CONTENT_TYPE_MOVIE)
                    .build(), false)
            .setLoadControl(DefaultLoadControl.Builder()
                .setBufferDurationsMs(2_000, 6_000, 1_000, 1_000)
                .build())
            .setMediaSourceFactory(DefaultMediaSourceFactory(
                MotionArtCache.dataSourceFactory(ctx, http)))
            .build().apply { volume = 0f; repeatMode = Player.REPEAT_MODE_ONE }
    }
    DisposableEffect(exo, key) {
        val handler = Handler(Looper.getMainLooper())
        var attempt = 0
        var wasReady = false
        var readyCounted = false
        var disposed = false
        fun load() {
            if (disposed) return
            // Fresh token URL per attempt; cache key is the
            // release, so a cached cover plays with no network.
            val uri = Api.motionArtUrl(track)
            if (MotionArtCache.isCached(ctx, key)) {
                PlaybackDiag.animCacheHit++
            }
            exo.setMediaItem(MediaItem.Builder()
                .setUri(uri)
                .setCustomCacheKey(key)
                .build())
            exo.prepare()
            exo.playWhenReady = true
        }
        val listener = object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                if (state != Player.STATE_READY) return
                val recovered = wasReady && attempt > 0
                wasReady = true
                MotionArtState.memory.markReady(key)
                if (!readyCounted) {
                    readyCounted = true
                    PlaybackDiag.animReady++
                    if (!MotionArtCache.isCached(ctx, key)) {
                        PlaybackDiag.animFetched++
                    }
                    PlaybackDiag.save(ctx)
                }
                if (recovered) {
                    Api.logProof("motion art recovered key=$key")
                }
                onReady()
            }
            override fun onPlayerError(
                error: androidx.media3.common.PlaybackException) {
                var cause: Throwable? = error.cause
                while (cause != null &&
                    cause !is HttpDataSource
                        .InvalidResponseCodeException) {
                    cause = cause.cause
                }
                val httpCode = (cause as? HttpDataSource
                    .InvalidResponseCodeException)?.responseCode
                val failure = MotionArtPolicy.classify(httpCode)
                attempt++
                Api.logProof("motion art error code=" +
                    "${error.errorCode} http=$httpCode " +
                    "failure=$failure attempt=$attempt " +
                    "wasReady=$wasReady")
                if (MotionArtPolicy.shouldRetry(
                        attempt, failure, wasReady)) {
                    PlaybackDiag.animRetry++
                    if (wasReady) PlaybackDiag.animNoDowngrade++
                    PlaybackDiag.save(ctx)
                    handler.postDelayed({ load() },
                        if (wasReady)
                            MotionArtPolicy.RECOVER_DELAY_MS
                        else MotionArtPolicy.RETRY_DELAY_MS)
                    return
                }
                if (wasReady ||
                    MotionArtState.memory.isKnown(key)) {
                    // No downgrade: a cover that has played is
                    // never replaced by the still on an error;
                    // keep the layer and try again slowly.
                    PlaybackDiag.animNoDowngrade++
                    PlaybackDiag.save(ctx)
                    attempt = 0
                    handler.postDelayed({ load() },
                        MotionArtPolicy.RETRY_DELAY_MS)
                    return
                }
                if (failure ==
                    MotionArtPolicy.Failure.DEFINITIVE) {
                    MotionArtState.memory.markNoArt(
                        key, System.currentTimeMillis())
                }
                PlaybackDiag.animStill++
                PlaybackDiag.save(ctx)
                onStill()
            }
        }
        exo.addListener(listener)
        load()
        onDispose {
            disposed = true
            handler.removeCallbacksAndMessages(null)
            exo.removeListener(listener)
            exo.stop(); exo.release()
        }
    }
    AndroidView(
        factory = { c ->
            PlayerView(c).apply {
                player = exo
                useController = false
                resizeMode = AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                setShutterBackgroundColor(android.graphics.Color.TRANSPARENT)
            }
        },
        modifier = Modifier.fillMaxSize().testTag("np_motion_art"),
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NowPlayingScreen(player: PlayerUi, actions: Actions, onClose: () -> Unit) {
    // Layout mirrors iPhone NowPlayingView metric-for-metric (dp == pt):
    // 24 margins, 40 top circles, square art min(78vw, 312) centred in the
    // flexible stage, 22/15 title/artist, 6 scrubber, 46/52/66/52/46
    // transport, 40 lyrics/share. Solid buttons (Android identity), no
    // Next-up card -- queue lives behind the top-right list button.
    val ctx = LocalContext.current
    val track = player.current
    // DJ Switch in-player (0.5.14): shared with miniplayer wave.
    val djSwitch = rememberDjSwitch(
        hasTrack = actions.currentTrack != null,
        playing = actions.playerPlaying,
        nextArtist = actions.queue
            .getOrNull(actions.queueIndex + 1)?.displayArtist,
        toggle = actions.togglePlayer,
        next = actions.nextPlayer,
        queue = actions.queue,
        queueIndex = actions.queueIndex,
        seekToIndex = actions.seekToQueueIndex,
    )
    var panel by remember { mutableStateOf("none") } // none | lyrics
    var showQueue by remember { mutableStateOf(false) }
    var scrubbing by remember { mutableStateOf<Float?>(null) }
    var motionFailed by remember(track?.videoId) { mutableStateOf(false) }
    var motionReady by remember(track?.videoId) { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    val actionsCtx = androidx.compose.ui.platform.LocalContext.current
    var addToPlaylist by remember { mutableStateOf(false) }
    var showSleep by remember { mutableStateOf(false) }
    var shareSheet by remember { mutableStateOf(false) }
    // Bundle189: lines picked in the lyrics panel -> share sheet
    // opens straight on the full-bleed lyrics poster with them.
    var lyricsShareLines by remember(track?.videoId) {
        mutableStateOf<List<String>?>(null) }
    // 0.5.56 iOS share shape: bottom share button shares
    // LYRICS when the lyrics page is open (picker in panel),
    // song poster otherwise. Increment = enter picking.
    var lyricsShareRequest by remember(track?.videoId) {
        mutableIntStateOf(0) }
    // Translate/Meaning pill state lives in the player now
    // (iOS LyricsPillRow above the title, outside the lyrics
    // viewport); the panel only reads it.
    val lyricsPrefs = remember {
        ctx.getSharedPreferences("themis", Context.MODE_PRIVATE) }
    var lyricsTranslateOn by remember {
        mutableStateOf(lyricsPrefs.getBoolean(
            "lyricsTranslateOn", false)) }
    var lyricsMeaningOn by remember {
        mutableStateOf(lyricsPrefs.getBoolean(
            "lyricsMeaningsOn", false)) }
    // iOS bundle195: lyrics left open must not stay over a
    // new song.
    LaunchedEffect(track?.videoId) { panel = "none" }
    var artFull by remember(track?.videoId) { mutableStateOf(false) }
    // Back from full-screen art closes the ART, not the player
    // (root BackHandler would otherwise close the whole player).
    BackHandler(enabled = artFull) { artFull = false }
    // Stage swipe (left next / right previous / down close),
    // shared by the artwork overlay and the empty stage around
    // it. Debounced: a swipe starting on the art reaches both
    // detectors and must only fire once.
    var lastStageSwipeMs by remember { mutableLongStateOf(0L) }
    fun stageSwipe(totalX: Float, totalY: Float, threshold: Float) {
        val now = System.currentTimeMillis()
        if (now - lastStageSwipeMs < 400) return
        when {
            totalX < -threshold -> {
                lastStageSwipeMs = now
                player.controller?.seekToNextMediaItem()
            }
            totalX > threshold -> {
                lastStageSwipeMs = now
                val c = player.controller
                if (c != null && c.currentPosition > 3000)
                    c.seekTo(0)
                else c?.seekToPreviousMediaItem()
            }
            totalY > threshold -> {
                lastStageSwipeMs = now
                onClose()
            }
        }
    }
    var speed by remember { mutableStateOf(1f) }
    // Preload lyrics for this song and the next one as soon as the
    // player shows / the track changes -- tapping the lyrics
    // button must never start the fetch from cold.
    LaunchedEffect(track?.videoId) {
        val cur = track ?: return@LaunchedEffect
        LyricsCache.load(cur)
        // 10WH: warm current + next 2 behind the player.
        LyricsCache.prefetchIn(
            kotlinx.coroutines.CoroutineScope(
                kotlinx.coroutines.Dispatchers.IO),
            player.queue.drop(player.index.coerceAtLeast(0)))
    }
    val wash = rememberCoverColor(track?.art(240))
    val config = androidx.compose.ui.platform.LocalConfiguration.current
    // Art is bounded by width AND height: on short / high-density
    // screens (Infinix) a width-only 312dp square overflowed the
    // flexible stage and crowded title/transport. The stage
    // BoxWithConstraints below applies the final exact bound.
    // Bundle203 fluid art: no fixed 312dp / 38%-height cap --
    // art takes the full stage width (screen minus 24dp
    // margins); the stage BoxWithConstraints still bounds it
    // by the height actually left, so it never crowds out
    // title/transport on short screens.
    // iOS build212: smaller true square, min(width-84, 330).
    val artSize = minOf(config.screenWidthDp - 84, 330)
        .coerceAtLeast(160)

    Surface(Modifier.fillMaxSize().testTag("now_playing"), color = Bg) { // bundle182: bottom #121212
        if (track == null) {
            Box(Modifier.fillMaxSize(), Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("Nothing playing", color = Dim)
                    TextButton(onClick = onClose) { Text("Close", color = Color.White) }
                }
            }
            return@Surface
        }
        // Catalogue duration caps the stream tail (never extra duration).
        // Catalogue total only; unknown catalogue = unknown
        // state (--:--, empty bar), never 0:01 / full bar.
        val dur = track.durationMs?.takeIf { it >= 15_000 } ?: player.duration
        val pos = scrubbing?.let { (it * dur).toLong() } ?: player.position
        val liked = track.videoId in actions.likedIds

        Box(Modifier.fillMaxSize()
            .background(Brush.verticalGradient(
                listOf(wash.copy(alpha = 0.45f), Bg, Bg)))) { // bundle182: wash lands on #121212
            Column(Modifier.fillMaxSize()
                .windowInsetsPadding(WindowInsets.statusBars)
                .navigationBarsPadding()
                .padding(horizontal = 24.dp)) {
                Spacer(Modifier.height(8.dp))
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    SolidCircleButton(KubaiIcons.ChevronDown, "Close",
                        size = 40, iconSize = 22, bare = true) { onClose() }
                    Spacer(Modifier.weight(1f))
                    SolidCircleButton(KubaiIcons.Playlist, "Queue",
                        active = showQueue, size = 40, iconSize = 22, bare = true,
                        modifier = Modifier.testTag("np_queue_btn")) {
                        showQueue = true
                    }
                    Spacer(Modifier.width(10.dp))
                    Box {
                        SolidCircleButton(KubaiIcons.MoreHorizontal, "More",
                            size = 40, iconSize = 20, bare = true) { menu = true }
                        DropdownMenu(expanded = menu, onDismissRequest = { menu = false },
                            containerColor = ThemisAppearance.menuFill(CardRaised),
                            shape = RoundedCornerShape(16.dp)) {
                            // Bundle187: single Share row first.
                            DropdownMenuItem(text = { Text("Share", color = Color.White) },
                                onClick = { menu = false; shareSheet = true })
                            DropdownMenuItem(text = { Text("Play next", color = Color.White) },
                                onClick = { menu = false; actions.playNext(track) })
                            DropdownMenuItem(text = { Text("Add to queue", color = Color.White) },
                                onClick = { menu = false; actions.addToQueue(track) })
                            DropdownMenuItem(text = { Text("Add to playlist", color = Color.White) },
                                onClick = { menu = false; addToPlaylist = true })
                            run {
                                val downloadRecords by
                                    Downloads.records.collectAsState()
                                DownloadMenuItem(
                                    track,
                                    downloadRecords.firstOrNull {
                                        it.key == track.videoId
                                    },
                                    actions) { menu = false }
                            }
                            DropdownMenuItem(text = { Text("Go to artist", color = Color.White) },
                                onClick = {
                                    menu = false; onClose(); actions.openArtist(track.displayArtist)
                                })
                            DropdownMenuItem(
                                text = { Text(if (liked) "Co-signed" else "Co-sign",
                                    color = Color.White) },
                                onClick = {
                                    menu = false; actions.toggleLike(track)
                                })
                            DropdownMenuItem(
                                text = { Text("Sleep timer", color = Color.White) },
                                onClick = { menu = false; showSleep = true })
                            DropdownMenuItem(
                                text = { Text("Hide this song", color = Color.White) },
                                onClick = {
                                    menu = false
                                    Parity198.hide(actionsCtx, track)
                                    actions.toast("Hidden — it will not show in search or mixes")
                                    player.controller?.seekToNextMediaItem()
                                })
                            DropdownMenuItem(
                                text = { Text(
                                    if (Parity198.privateSession)
                                        "Private session: on"
                                    else "Private session: off",
                                    color = Color.White) },
                                onClick = {
                                    menu = false
                                    Parity198.setPrivate(actionsCtx,
                                        !Parity198.privateSession)
                                    actions.toast(if (Parity198.privateSession)
                                        "Private session on — listening is not recorded"
                                        else "Private session off")
                                })
                        }
                    }
                }

                // Stage: art centred in the space above the titles, like iPhone.
                // BoxWithConstraints: art never exceeds the stage that
                // actually remains after insets/title/transport.
                BoxWithConstraints(
                    Modifier.fillMaxWidth().weight(1f)
                        // Swipe-down/next/prev used to work ONLY on
                        // the art square; the empty stage around it
                        // was dead. Same drag on the whole stage
                        // (lyrics excluded: vertical drag there is
                        // scroll). Art swipes debounce in stageSwipe.
                        .pointerInput(panel, track.videoId) {
                            if (panel == "lyrics")
                                return@pointerInput
                            val threshold = 60.dp.toPx()
                            var totalX = 0f
                            var totalY = 0f
                            detectDragGestures(
                                onDragStart = {
                                    totalX = 0f; totalY = 0f
                                },
                                onDragEnd = {
                                    stageSwipe(totalX, totalY,
                                        threshold)
                                },
                                onDragCancel = {
                                    totalX = 0f; totalY = 0f
                                },
                            ) { change, amount ->
                                change.consume()
                                totalX += amount.x
                                totalY += amount.y
                            }
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    val stageArt = minOf(
                        artSize,
                        maxWidth.value.toInt(),
                        maxHeight.value.toInt(),
                    ).coerceAtLeast(120)
                    when (panel) {
                        // 0.5.56: lyrics fill the WHOLE stage
                        // down to the title (iOS stage
                        // maxHeight infinity), not the
                        // art-height box.
                        "lyrics" -> Box(Modifier.fillMaxSize()) {
                            // Tap a synced line: seek + play from there.
                            LyricsPanel(track, player.position,
                                playing = player.playing,
                                bgTint = wash,
                                translateOn = lyricsTranslateOn,
                                meaningOn = lyricsMeaningOn,
                                shareRequest = lyricsShareRequest,
                                onShareLines = { picked ->
                                    lyricsShareLines = picked
                                }) { ms ->
                                player.controller?.seekTo(ms)
                                player.controller?.play()
                                Api.logProof("lyric seek to=$ms")
                            }
                        }
                        else -> Box(
                            Modifier.size(stageArt.dp)
                                .shadow(24.dp, RoundedCornerShape(8.dp))
                                .clip(RoundedCornerShape(8.dp)).background(Card)
                                .testTag("np_art"),
                        ) {
                            if (motionArtAllowed(LocalContext.current) && !motionFailed) {
                                // Square asset in the square stage,
                                // centre-crop fill (ZOOM) like the
                                // Discover video layer: a portrait-
                                // only fallback fills the box instead
                                // of pillarboxing/squeezing, which is
                                // what VideoView (fit-only, no crop
                                // control) did with the tall asset.
                                MotionArtLayer(track,
                                    onReady = { motionReady = true },
                                    onStill = {
                                        // No downgrade: once the
                                        // animated cover has
                                        // played, a later still
                                        // verdict never replaces
                                        // it (0.5.21).
                                        if (!motionReady) {
                                            motionFailed = true
                                        }
                                    })
                                if (!motionReady) Cover(track.art(1024),
                                    Modifier.fillMaxSize(), radius = 8,
                                    desc = track.title, trimBars = true,
                                    contentScale = ContentScale.Fit,
                                    placeholderUrl = track.art(240),
                                    fallbacks = track.artFallbacks())
                            } else {
                                Cover(track.art(1024), Modifier.fillMaxSize(), radius = 8,
                                    desc = track.title, trimBars = true,
                                    contentScale = ContentScale.Fit,
                                    placeholderUrl = track.art(240),
                                    fallbacks = track.artFallbacks())
                            }
                            // iPhone stage gestures: swipe the art
                            // left = next, right = previous, down =
                            // close (60dp). Tap keeps Android's
                            // full-screen art. Overlay sits above
                            // the motion VideoView, which would
                            // otherwise consume every touch.
                            Box(Modifier.fillMaxSize()
                                .pointerInput(track.videoId) {
                                    detectTapGestures { artFull = true }
                                }
                                .pointerInput(track.videoId) {
                                    val threshold = 60.dp.toPx()
                                    var totalX = 0f
                                    var totalY = 0f
                                    detectDragGestures(
                                        onDragStart = {
                                            totalX = 0f; totalY = 0f
                                        },
                                        onDragEnd = {
                                            stageSwipe(totalX, totalY,
                                                threshold)
                                        },
                                        onDragCancel = {
                                            totalX = 0f; totalY = 0f
                                        },
                                    ) { change, amount ->
                                        change.consume()
                                        totalX += amount.x
                                        totalY += amount.y
                                    }
                                }
                                .testTag("np_art_gestures"))
                        }
                    }
                }

                // iOS LyricsPillRow: Translate/Meaning small
                // right-side pills in a reserved row ABOVE
                // the title, outside the lyrics viewport --
                // never overlaying a lyric line.
                if (panel == "lyrics") {
                    Row(Modifier.fillMaxWidth().height(36.dp)
                        .padding(top = 8.dp)
                        .testTag("np_lyrics_pill_row"),
                        horizontalArrangement =
                            Arrangement.spacedBy(8.dp,
                                Alignment.End),
                        verticalAlignment =
                            Alignment.CenterVertically) {
                        @Composable
                        fun Pill(label: String,
                                 icon: ImageVector,
                                 on: Boolean, tag: String,
                                 onTap: () -> Unit) {
                            val fg = if (on) Color.White
                                else Color.White.copy(alpha = 0.65f)
                            Box(Modifier.height(28.dp)
                                .clip(RoundedCornerShape(99.dp))
                                .background(wash.copy(
                                    alpha = if (on) 0.38f
                                        else 0.18f))
                                .border(1.dp,
                                    wash.copy(alpha = 0.45f),
                                    RoundedCornerShape(99.dp))
                                .clickable { onTap() }
                                .padding(horizontal = 10.dp)
                                .testTag(tag),
                                Alignment.Center) {
                                Row(verticalAlignment =
                                        Alignment.CenterVertically) {
                                    Icon(icon, null, tint = fg,
                                        modifier =
                                            Modifier.size(12.dp))
                                    Spacer(Modifier.width(5.dp))
                                    Text(label, color = fg,
                                        fontSize = 11.sp,
                                        fontWeight =
                                            FontWeight.Bold)
                                }
                            }
                        }
                        Pill("Translate",
                            KubaiIcons.MessageCircle,
                            lyricsTranslateOn,
                            "np_lyrics_translate") {
                            lyricsTranslateOn =
                                !lyricsTranslateOn
                            lyricsPrefs.edit().putBoolean(
                                "lyricsTranslateOn",
                                lyricsTranslateOn).apply()
                        }
                        Pill("Meaning", KubaiIcons.Library,
                            lyricsMeaningOn,
                            "np_lyrics_meaning") {
                            lyricsMeaningOn = !lyricsMeaningOn
                            lyricsPrefs.edit().putBoolean(
                                "lyricsMeaningsOn",
                                lyricsMeaningOn).apply()
                        }
                    }
                }

                // Title row: 22 bold one line, 15 artist,
                // 44 bare speed. NO heart here (Excel Dec30,
                // lyrics/player screenshot: "no heart here")
                // -- like lives in the miniplayer heart and
                // the ... menu Co-sign row only.
                Row(Modifier.fillMaxWidth().padding(top = 16.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(track.title, color = Color.White, fontSize = 22.sp,
                            fontWeight = FontWeight.Bold, letterSpacing = (-0.5).sp,
                            maxLines = 1, overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.testTag("np_title"))
                        Spacer(Modifier.height(3.dp))
                        Text(track.displayArtist + " ›", color = Color.White.copy(alpha = 0.6f),
                            fontSize = 15.sp, maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.clickable {
                                onClose(); actions.openArtist(track.displayArtist)
                            })
                    }
                    Spacer(Modifier.width(14.dp))
                    Box(Modifier.touch48()
                        .buttonSemantics("Playback speed $speed")
                        .clickable {
                            speed = when (speed) {
                                1f -> 1.25f; 1.25f -> 1.5f; 1.5f -> 0.75f; else -> 1f
                            }
                            player.controller?.setPlaybackSpeed(speed)
                        }, Alignment.Center) {
                        // 0.5.56 bare speed (iOS bundle201:
                        // bare glyph, no capsule/disc).
                        Box(Modifier.size(44.dp), Alignment.Center) {
                            Text(if (speed == 1f) "1x"
                                else "${speed}x",
                                color = Color.White, fontSize = 13.sp,
                                fontWeight = FontWeight.Bold)
                        }
                    }
                }

                // Scrubber: 6dp bar, thumb only while scrubbing, 44dp hit area.
                Spacer(Modifier.height(14.dp))
                var scrubW by remember { mutableIntStateOf(1) }
                val frac = if (dur > 0) (pos.toFloat() / dur).coerceIn(0f, 1f) else 0f
                BoxWithConstraints(Modifier.fillMaxWidth().height(44.dp).testTag("np_seek")
                    .onSizeChanged { scrubW = it.width.coerceAtLeast(1) }
                    .pointerInput(dur) {
                        // iPhone NowPlaying:489 DragGesture(
                        // minimumDistance: 0): the preview follows
                        // the finger from touch-DOWN and the seek
                        // lands on release, tap and drag alike.
                        // The old tap+horizontal-drag pair only
                        // previewed after touch slop and sought a
                        // tap on lift with no preview at all.
                        awaitEachGesture {
                            val down = awaitFirstDown()
                            if (dur <= 0) return@awaitEachGesture
                            scrubbing = (down.position.x / scrubW)
                                .coerceIn(0f, 1f)
                            var up = false
                            while (!up) {
                                val event = awaitPointerEvent()
                                val change = event.changes
                                    .firstOrNull { it.id == down.id }
                                    ?: break
                                if (change.pressed) {
                                    change.consume()
                                    scrubbing = (change.position.x /
                                        scrubW).coerceIn(0f, 1f)
                                } else {
                                    up = true
                                }
                            }
                            val target = ((scrubbing ?: 0f) * dur)
                                .toLong().coerceIn(0, dur)
                            player.controller?.seekTo(target)
                            Api.logProof("seek to=$target dur=$dur")
                            scrubbing = null
                        }
                    }) {
                    Box(Modifier.fillMaxWidth().height(6.dp)
                        .align(Alignment.CenterStart)
                        .clip(RoundedCornerShape(99.dp))
                        .background(Color.White.copy(alpha = 0.16f))) {
                        Box(Modifier.fillMaxWidth(frac).height(6.dp)
                            .background(Color.White))
                    }
                    // Knob always visible (0.5.13), not only while
                    // scrubbing: filled track + knob read as progress.
                    Box(
                        Modifier.size(12.dp)
                            .offset(x = (maxWidth * frac) - 6.dp)
                            .align(Alignment.CenterStart)
                            .clip(CircleShape).background(Color.White))
                }
                Row(Modifier.fillMaxWidth()) {
                    Text(fmtTime(pos), color = Faint,
                        fontSize = 12.sp, fontFamily = FontFamily.Monospace,
                        modifier = Modifier.testTag("np_position"))
                    Spacer(Modifier.weight(1f))
                    Text(if (dur > 0) fmtTime(dur) else "--:--", color = Faint,
                        fontSize = 12.sp, fontFamily = FontFamily.Monospace)
                }

                // Transport: bare shuffle/repeat with dot, 52 prev/next, 66 play.
                Spacer(Modifier.height(16.dp))
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween) {
                    Box(Modifier.touch48().pressFeedback(0.90f)
                        .buttonSemantics("Shuffle",
                            selected = player.shuffle)
                        .clickable {
                        val c = player.controller ?: return@clickable
                        c.shuffleModeEnabled = !c.shuffleModeEnabled
                        player.shuffle = c.shuffleModeEnabled
                    }, Alignment.Center) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            Icon(KubaiIcons.Shuffle, null, tint = Color.White,
                                modifier = Modifier.size(26.dp))
                            if (player.shuffle) Box(Modifier.size(4.dp)
                                .clip(CircleShape).background(Color.White))
                        }
                    }
                    IconButton(onClick = {
                        val c = player.controller ?: return@IconButton
                        if (c.currentPosition > 3000) c.seekTo(0)
                        else c.seekToPreviousMediaItem()
                    }, Modifier.size(52.dp).pressFeedback(0.90f)
                        .testTag("np_prev")) {
                        Icon(KubaiIcons.SkipBackFilled, "Previous", tint = Color.White,
                            modifier = Modifier.size(30.dp))
                    }
                    Box(Modifier.size(66.dp).pressFeedback(0.92f)
                        .shadow(16.dp, CircleShape)
                        .clip(CircleShape).background(Color.White)
                        .clickable {
                            if (player.playing) player.controller?.pause()
                            else player.controller?.play()
                        }.testTag("np_play"), Alignment.Center) {
                        MorphGlyph(active = player.playing, swell = 1.14f,
                            iconFor = { if (it) KubaiIcons.PauseFilled
                                else KubaiIcons.PlayFilled },
                            desc = "Play/Pause", tint = Color.Black, sizeDp = 34)
                    }
                    IconButton(onClick = { player.controller?.seekToNextMediaItem() },
                        Modifier.size(52.dp).pressFeedback(0.90f)
                            .testTag("np_next")) {
                        Icon(KubaiIcons.SkipForwardFilled, "Next", tint = Color.White,
                            modifier = Modifier.size(30.dp))
                    }
                    Box(Modifier.touch48().pressFeedback(0.90f)
                        .buttonSemantics("Repeat",
                            selected = player.repeat !=
                                Player.REPEAT_MODE_OFF)
                        .clickable {
                        val c = player.controller ?: return@clickable
                        c.repeatMode = when (c.repeatMode) {
                            Player.REPEAT_MODE_OFF -> Player.REPEAT_MODE_ALL
                            Player.REPEAT_MODE_ALL -> Player.REPEAT_MODE_ONE
                            else -> Player.REPEAT_MODE_OFF
                        }
                        // Reflect the tap now; the 500ms poll is
                        // truth-sync, not the UI update path.
                        player.repeat = c.repeatMode
                    }.testTag("np_repeat"), Alignment.Center) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            Icon(if (player.repeat == Player.REPEAT_MODE_ONE)
                                KubaiIcons.RepeatOne else KubaiIcons.Repeat,
                                when (player.repeat) {
                                    Player.REPEAT_MODE_ONE -> "Repeat one"
                                    Player.REPEAT_MODE_ALL -> "Repeat all"
                                    else -> "Repeat off"
                                }, tint = Color.White,
                                modifier = Modifier.size(26.dp))
                            if (player.repeat == Player.REPEAT_MODE_ALL)
                                Box(Modifier.size(5.dp)
                                    .clip(CircleShape).background(Color.White))
                        }
                    }
                }

                Spacer(Modifier.height(8.dp))
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween) {
                    SolidCircleButton(KubaiIcons.Lyrics, "Lyrics",
                        active = panel == "lyrics", size = 40, iconSize = 24, bare = true,
                        modifier = Modifier.testTag("np_lyrics_btn")) {
                        panel = if (panel == "lyrics") "none" else "lyrics"
                    }
                    // Bottom DJ pill (Excel pick, 0.5.11): centre
                    // of lyrics/share row, same outline pill
                    // language as DJ screen.
                    // Session gate (Excel 2026-12-22): hidden on
                    // fresh launch; appears only after DJ was
                    // opened, talked and closed once this
                    // session (DjSession), then stays in the
                    // fullscreen player. Lyrics/share do not
                    // move: a 40dp spacer holds the centre.
                    // Tap = DJ Switch from inside the player
                    // (Excel clarification): it does NOT reopen
                    // the DJ screen and does NOT close the
                    // player. Copied from DjScreen's DJ Switch:
                    // pause under the line, Brian pivot line
                    // talks again, next DJ song, play.
                    if (ThemisFlags.DJ_ENABLED &&
                        DjSession.pillUnlocked) {
                    Box(Modifier.pressFeedback(0.92f)
                    .clip(RoundedCornerShape(99.dp))
                    .background(wash.copy(alpha = 0.18f))
                    .border(1.dp, wash.copy(alpha = 0.35f),
                        RoundedCornerShape(99.dp))
                    .clickable { djSwitch() }
                    .padding(horizontal = 22.dp, vertical = 9.dp)
                    .testTag("np_dj_btn"),
                    Alignment.Center) {
                    Text("DJ", color = Color.White, fontSize = 14.sp,
                        fontWeight = FontWeight.Bold)
                    }
                    } else {
                        Spacer(Modifier.width(40.dp))
                    }
                    SolidCircleButton(KubaiIcons.Share,
                        if (panel == "lyrics") "Share lyrics"
                        else "Share",
                        size = 40, iconSize = 24, bare = true,
                        modifier = Modifier.testTag("np_share_btn")) {
                        // iOS bundle189: on the lyrics page
                        // this button shares lyrics (line
                        // picker -> poster); off it, the
                        // song poster one-tap.
                        if (panel == "lyrics")
                            lyricsShareRequest++
                        else shareSheet = true
                    }
                }
                // Bundle193: AutoMix/FlowMix labels removed
                // from the player -- both live in Settings
                // only (settings_automix/flowmix_switch).
                // Parity12: visualizer, co-sign, sleep timer, share card.
                if (ParityAudio.visualizerOn) {
                    Spacer(Modifier.height(10.dp))
                    VisualizerBars(player.playing)
                }
                // 0.5.8: no Co-sign / Sleep / Share-card text pills
                // in the player (iPhone has none). Sleep lives in
                // Settings + the overflow menu; co-sign and share
                // exports live in the overflow / share sheet. An
                // armed sleep timer still shows its countdown.
                if (ParityAudio.sleepUntilMs > 0 ||
                    ParityAudio.sleepAtTrackEnd) {
                    Spacer(Modifier.height(10.dp))
                    SleepCountdownText()
                }
                Spacer(Modifier.height(14.dp))
            }
        }
        if (addToPlaylist) AddToPlaylistSheet(track, actions) {
            addToPlaylist = false
        }
        if (showSleep) SleepTimerDialog { showSleep = false }
        if (showQueue) QueueSheet(player, actions) { showQueue = false }
        // Share sheet composes OVER the player (ModalBottomSheet),
        // never a destination hidden behind it (0.5.8).
        if (shareSheet) ShareSheet(track, actions, startAtPoster = true) { shareSheet = false }
        lyricsShareLines?.let { picked ->
            ShareSheet(track, actions, startAtPoster = true,
                lyricLines = picked) { lyricsShareLines = null }
        }
        if (artFull) {
            // Full-screen artwork: black, edge-to-edge cover,
            // title/artist under it, tap anywhere or X to close.
            Box(Modifier.fillMaxSize().background(Color.Black)
                .clickable { artFull = false }
                .testTag("np_art_fullscreen")) {
                Column(Modifier.fillMaxSize(),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center) {
                    Box(Modifier.fillMaxWidth().aspectRatio(1f)) {
                        Cover(track.art(1024),
                            Modifier.fillMaxSize(),
                            radius = 0, desc = track.title,
                            contentScale = ContentScale.Fit,
                            placeholderUrl = track.art(240))
                        // Full-screen shows the same animated
                        // cover as the square stage (cache-hit
                        // second layer), never a still downgrade
                        // of a cover that is animating below.
                        if (motionArtAllowed(LocalContext.current) && !motionFailed) {
                            MotionArtLayer(track,
                                onReady = { motionReady = true },
                                onStill = { })
                        }
                    }
                    Spacer(Modifier.height(20.dp))
                    Text(track.title, color = Color.White, fontSize = 20.sp,
                        fontWeight = FontWeight.Bold, maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(horizontal = 24.dp))
                    Spacer(Modifier.height(4.dp))
                    Text(track.displayArtist, color = Dim, fontSize = 15.sp,
                        maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(horizontal = 24.dp))
                }
                Box(Modifier.align(Alignment.TopEnd)
                    .padding(top = 16.dp, end = 16.dp)) {
                    SolidCircleButton(KubaiIcons.X, "Close artwork",
                        size = 44, iconSize = 22,
                        modifier = Modifier.testTag("np_art_close")) {
                        artFull = false
                    }
                }
            }
        }
    }
}

/** Lyrics preload cache. Root cause of the slow lyrics button:
 *  the fetch only started when LyricsPanel first composed, i.e.
 *  after the tap. Bundle197: warmed at play time, on every
 *  track/next change and on queue refill (current + next),
 *  plus Discover settle and Now Playing show; memory AND
 *  disk (filesDir/lyrics-cache, raw endpoint JSON), so the
 *  panel renders instantly with no spinner even after
 *  process death. One in-flight fetch per song; failures
 *  and plain not_found misses are not cached, so a later
 *  tap can retry. */
/** iPhone TranslateLanguage.allCases, same order. The
 *  server takes the language name (max 10 chars;
 *  "Portuguese" is exactly 10). Bundle193: chosen in
 *  Settings, read by LyricsPanel. */
internal val TranslateLanguages = listOf(
    "English", "Spanish", "French", "Portuguese", "German",
    "Italian", "Japanese", "Korean", "Yoruba", "Igbo", "Hausa",
    "Pidgin")

object LyricsCache {
    data class Entry(val lines: List<Pair<Long, String>>, val plain: String?, val label: String? = null, val reason: String? = null,
        // Per-line meanings, parallel to lines (iPhone
        // NowPlaying:948 hold-for-meaning). Filled by
        // loadMeanings, never blocking the lyrics themselves.
        val meanings: List<String?> = emptyList(),
        val translations: List<String?> = emptyList(),
        // Language [translations] were fetched in; a
        // Settings language change must not serve the
        // previous language from cache (bundle193).
        val translationsLang: String = "",
        // Bundle198: meaning model + confidence as the
        // server reports them (shown under a meaning).
        val meaningModel: String? = null,
        val meaningConfidence: Double? = null)
    private val cache = mutableMapOf<String, Entry>()
    private val inFlight = mutableSetOf<String>()
    // 10WH: the one live prefetch loop + its window ids, so a
    // skip/advance cancels the stale loop instead of stacking
    // another whole-queue loop beside it.
    private var prefetchJob: Job? = null
    private var prefetchIds: List<String?> = emptyList()
    private var diskDir: File? = null

    fun init(ctx: Context) {
        diskDir = File(ctx.filesDir, "lyrics-cache")
            .apply { mkdirs() }
    }

    private fun diskFile(vid: String): File? = diskDir?.let {
        File(it, vid.replace(Regex("[^A-Za-z0-9_-]"), "_")
            + ".json")
    }

    private fun parse(o: JSONObject): Entry {
        val arr = o.optJSONArray("lines")
        val out = mutableListOf<Pair<Long, String>>()
        val meanings = mutableListOf<String?>()
        if (arr != null) for (i in 0 until arr.length()) {
            val l = arr.optJSONObject(i) ?: continue
            val text = l.optStr("text")
            if (text.isNotBlank()) {
                out += l.optDouble(
                    "startMs", l.optDouble("start_ms", 0.0)).toLong() to text
                meanings += l.optStr("meaning")
                    .ifBlank { null }
            }
        }
        return Entry(out, o.optStr("plain").ifBlank { null },
            o.optStr("label").ifBlank { null },
            o.optStr("no_lyrics_reason").ifBlank { null },
            meanings,
            meaningModel = listOf("meaning_model", "model")
                .firstNotNullOfOrNull {
                    o.optStr(it).ifBlank { null } },
            meaningConfidence = listOf("meaning_confidence",
                "confidence").firstNotNullOfOrNull { k ->
                if (o.has(k) && !o.isNull(k))
                    o.optDouble(k).takeIf { it > 0.0 } else null })
    }

    private fun remember(vid: String, entry: Entry) {
        if (cache.size >= 40 && vid !in cache)
            cache.keys.firstOrNull()?.let { cache.remove(it) }
        cache[vid] = entry
    }

    /** Disk hit promotes to memory. Synchronous small-file
     *  read: peek() runs in LyricsPanel composition and a
     *  cached song must render on the first frame, no
     *  spinner. A miss is one exists() check; a hit is
     *  memory-served from then on. */
    private fun readDisk(vid: String): Entry? {
        val f = diskFile(vid) ?: return null
        if (!f.isFile) return null
        val entry = runCatching {
            parse(JSONObject(f.readText()))
        }.getOrNull() ?: run { f.delete(); return null }
        if (entry.reason == "not_found") {
            f.delete(); return null
        }
        remember(vid, entry)
        return entry
    }

    private fun writeDisk(vid: String, o: JSONObject) {
        val f = diskFile(vid) ?: return
        runCatching {
            f.writeText(o.toString())
            // Bound disk: keep the newest 200 songs.
            val files = diskDir?.listFiles()
                ?.sortedBy { it.lastModified() } ?: return
            if (files.size > 200)
                files.take(files.size - 200)
                    .forEach { it.delete() }
        }
    }

    /** Warm current + next 2 of [tracks] in order on [scope];
     *  already-cached songs cost a map/disk check only.
     *  10WH: capped window, not the whole queue -- warming all
     *  ~50 fired a sequential fetch per queued song on every
     *  play/skip/queue change, loops stacked, and a dropped
     *  fetch (misses are never cached) was retried by every
     *  stacked loop. Advance/skip/refill re-triggers this, so
     *  the window refills as the queue moves and songs never
     *  reached are never fetched. A new window cancels the
     *  stale loop; load() waiters on a cancelled fetch fall
     *  through and fetch it themselves. */
    fun prefetchIn(scope: CoroutineScope, tracks: List<Track>) {
        val todo = tracks.distinctBy { it.videoId }
            .filter { !it.videoId.isNullOrBlank() &&
                !LocalImports.isLocal(it.videoId) }
            .take(3)
        if (todo.isEmpty()) return
        val ids = todo.map { it.videoId }
        if (prefetchJob?.isActive == true && ids == prefetchIds)
            return
        prefetchJob?.cancel()
        prefetchIds = ids
        prefetchJob = scope.launch { for (t in todo) load(t) }
    }

    fun peek(videoId: String?): Entry? = videoId?.let {
        cache[it] ?: readDisk(it)
    }

    suspend fun load(track: Track): Entry? {
        val vid = track.videoId?.takeIf { it.isNotBlank() } ?: return null
        if (LocalImports.isLocal(vid)) return null
        cache[vid]?.let { return it }
        readDisk(vid)?.let { return it }
        // Another caller (preload) is already fetching: wait for it
        // instead of firing a duplicate request.
        var waited = 0
        while (vid in inFlight && cache[vid] == null && waited < 100) {
            delay(100); waited++
        }
        cache[vid]?.let { return it }
        if (vid in inFlight) return null
        inFlight += vid
        try {
            val o = Api.get("lyrics", mapOf(
                "video_id" to vid,
                "title" to track.title,
                "artist" to track.displayArtist,
                "duration_ms" to (track.durationMs ?: 0L).toString(),
            ))
            val entry = parse(o)
            // Never cache a plain miss (memory or disk):
            // instrumental classification upgrades it.
            if (entry.reason != "not_found") {
                remember(vid, entry)
                writeDisk(vid, o)
            }
            return entry
        } catch (e: kotlin.coroutines.cancellation.CancellationException) {
            throw e
        } catch (e: Exception) {
            return null
        } finally {
            inFlight -= vid
        }
    }

    /** Meanings are a second, slower fetch (iPhone sends
     *  meanings=1; a cold explain can take seconds). Lyrics
     *  render first, meanings land when they land and are
     *  cached on the entry. Aligned by line startMs. */
    suspend fun loadMeanings(track: Track): List<String?> {
        val vid = track.videoId?.takeIf { it.isNotBlank() }
            ?: return emptyList()
        if (LocalImports.isLocal(vid)) return emptyList()
        val cached = cache[vid] ?: load(track) ?: return emptyList()
        if (cached.meanings.any { it != null })
            return cached.meanings
        return try {
            val o = Api.get("lyrics", mapOf(
                "video_id" to vid,
                "title" to track.title,
                "artist" to track.displayArtist,
                "duration_ms" to (track.durationMs ?: 0L).toString(),
                "meanings" to "1",
            ))
            val byStart = mutableMapOf<Long, String>()
            val arr = o.optJSONArray("lines")
            if (arr != null) for (i in 0 until arr.length()) {
                val l = arr.optJSONObject(i) ?: continue
                val meaning = l.optStr("meaning")
                if (meaning.isNotBlank()) byStart[l.optDouble(
                    "startMs", l.optDouble("start_ms", 0.0))
                    .toLong()] = meaning
            }
            val aligned = cached.lines.map { byStart[it.first] }
            if (aligned.any { it != null })
                cache[vid] = cached.copy(meanings = aligned,
                    meaningModel = listOf("meaning_model", "model")
                        .firstNotNullOfOrNull {
                            o.optStr(it).ifBlank { null } }
                        ?: cached.meaningModel,
                    meaningConfidence = listOf(
                        "meaning_confidence", "confidence")
                        .firstNotNullOfOrNull { k ->
                            if (o.has(k) && !o.isNull(k))
                                o.optDouble(k)
                                    .takeIf { it > 0.0 }
                            else null }
                        ?: cached.meaningConfidence)
            aligned
        } catch (e: kotlin.coroutines.cancellation.CancellationException) {
            throw e
        } catch (e: Exception) {
            emptyList()
        }
    }

    /** Translation fetch (bundle191; bundle193 language
     *  from Settings): translate=<language name> lines,
     *  aligned by startMs, cached on the entry per
     *  language. */
    suspend fun loadTranslations(track: Track,
                                 language: String = "English")
            : List<String?> {
        val vid = track.videoId?.takeIf { it.isNotBlank() }
            ?: return emptyList()
        if (LocalImports.isLocal(vid)) return emptyList()
        val cached = cache[vid] ?: load(track) ?: return emptyList()
        if (cached.translationsLang == language &&
            cached.translations.any { it != null })
            return cached.translations
        return try {
            val o = Api.get("lyrics", mapOf(
                "video_id" to vid,
                "title" to track.title,
                "artist" to track.displayArtist,
                "duration_ms" to (track.durationMs ?: 0L).toString(),
                "translate" to language,
            ))
            val byStart = mutableMapOf<Long, String>()
            val arr = o.optJSONArray("lines")
            if (arr != null) for (i in 0 until arr.length()) {
                val l = arr.optJSONObject(i) ?: continue
                val tr = l.optStr("translation")
                    .ifBlank { l.optStr("translated") }
                if (tr.isNotBlank()) byStart[l.optDouble(
                    "startMs", l.optDouble("start_ms", 0.0))
                    .toLong()] = tr
            }
            val aligned = cached.lines.map { byStart[it.first] }
            if (aligned.any { it != null })
                cache[vid] = cached.copy(
                    translations = aligned,
                    translationsLang = language)
            aligned
        } catch (e: kotlin.coroutines.cancellation.CancellationException) {
            throw e
        } catch (e: Exception) {
            emptyList()
        }
    }
}

/**
 * Bundle189 lyrics picker rule (Excel Dec 14, iOS/web parity):
 * a selection is at most 4 CONSECUTIVE lines. Tapping a line
 * outside the block (or past the 4-line limit) discards the
 * block and starts a new selection at that line. Tapping a
 * selected end shrinks the block; tapping a selected middle
 * restarts at that line, so the block is never gapped.
 */
internal fun toggleLyricPick(pick: Set<Int>, i: Int,
                             max: Int = 6): Set<Int> {
    if (pick.isEmpty()) return setOf(i)
    val lo = pick.min(); val hi = pick.max()
    return when {
        i in pick && pick.size == 1 -> emptySet()
        i == lo || i == hi -> pick - i
        i in pick -> setOf(i)
        (i == lo - 1 || i == hi + 1) && pick.size < max ->
            pick + i
        else -> setOf(i)
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun LyricsPanel(track: Track, positionMs: Long,
                playing: Boolean = false,
                bgTint: Color = Color.Black,
                // 0.5.56: pill state hoisted to the player
                // (iOS LyricsPillRow above the title); panel
                // is lines only, full stage height.
                translateOn: Boolean = false,
                meaningOn: Boolean = false,
                // Increment from the player's bottom share
                // button = enter line picking (iOS lyrics
                // share picker).
                shareRequest: Int = 0,
                onShareLines: (List<String>) -> Unit = {},
                onSeekPlay: (Long) -> Unit = {}) {
    val cached = LyricsCache.peek(track.videoId)
    var lines by remember(track.videoId) {
        mutableStateOf(cached?.lines ?: emptyList()) }
    var plain by remember(track.videoId) { mutableStateOf(cached?.plain) }
    var meanings by remember(track.videoId) {
        mutableStateOf(cached?.meanings ?: emptyList()) }
    var meaningModel by remember(track.videoId) {
        mutableStateOf(cached?.meaningModel) }
    var meaningConfidence by remember(track.videoId) {
        mutableStateOf(cached?.meaningConfidence) }
    var expandedMeaning by remember(track.videoId) {
        mutableStateOf<Int?>(null) }
    // Bundle193: translation state comes from Settings
    // (lyricsTranslateOn / translateLanguage); the panel
    // pill toggles the same pref, so both stay in sync.
    val translatePrefs = LocalContext.current
        .getSharedPreferences("themis", Context.MODE_PRIVATE)
    val translateLanguage = translatePrefs
        .getString("translateLanguage", "English") ?: "English"
    var translations by remember(track.videoId) {
        mutableStateOf(
            if (cached?.translationsLang == translateLanguage)
                cached.translations else emptyList()) }
    var translationsLang by remember(track.videoId) {
        mutableStateOf(
            if (cached?.translationsLang == translateLanguage)
                translateLanguage else "") }
    val scope = rememberCoroutineScope()
    var status by remember(track.videoId) {
        mutableStateOf(if (cached != null) (if (cached.lines.isEmpty() && cached.plain == null) cached.label ?: "No lyrics for this one." else "") else "Loading lyrics…") }
    // Bundle195: scroll state resets on every new track --
    // the unkeyed state carried the old song's scroll offset
    // into the new lyrics.
    val listState = remember(track.videoId) {
        androidx.compose.foundation.lazy.LazyListState() }

    LaunchedEffect(track.videoId) {
        if (LyricsCache.peek(track.videoId) != null) return@LaunchedEffect
        val entry = LyricsCache.load(track)
        if (entry == null) {
            if (lines.isEmpty() && plain == null)
                status = "Lyrics could not load."
        } else {
            lines = entry.lines
            plain = entry.plain
            status = when {
                entry.lines.isNotEmpty() -> ""
                entry.plain != null -> ""
                else -> entry.label ?: "No lyrics for this one."
            }
        }
    }

    // Bundle193: Settings translation on = load in the
    // chosen language without waiting for a pill tap; a
    // language change refetches (cache is per-language).
    LaunchedEffect(track.videoId, lines.isNotEmpty(),
                   translateOn, translateLanguage) {
        if (translateOn && lines.isNotEmpty() &&
            translationsLang != translateLanguage) {
            val loaded = LyricsCache.loadTranslations(
                track, translateLanguage)
            if (loaded.any { it != null }) {
                translations = loaded
                translationsLang = translateLanguage
            }
        }
    }

    // Meanings land after the words (second fetch, cached).
    LaunchedEffect(track.videoId, lines.isNotEmpty()) {
        if (lines.isNotEmpty() &&
            meanings.none { it != null }) {
            val loaded = LyricsCache.loadMeanings(track)
            if (loaded.any { it != null }) meanings = loaded
            LyricsCache.peek(track.videoId)?.let {
                meaningModel = it.meaningModel
                meaningConfidence = it.meaningConfidence
            }
        }
    }

    // Bundle195 sync offset fix (general, Hello included):
    // positionMs arrives on the 500ms UI poll, so the active
    // line lagged the voice by up to half a second. Anchor
    // to each poll value and interpolate locally at 100ms
    // while playing; paused/seek re-anchors instantly.
    var anchorPos by remember(track.videoId) {
        mutableLongStateOf(positionMs) }
    var anchorAt by remember(track.videoId) {
        mutableLongStateOf(System.currentTimeMillis()) }
    var tickNow by remember(track.videoId) {
        mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(positionMs, playing) {
        anchorPos = positionMs
        anchorAt = System.currentTimeMillis()
        tickNow = anchorAt
    }
    LaunchedEffect(playing, track.videoId) {
        while (playing) {
            delay(100)
            tickNow = System.currentTimeMillis()
        }
    }
    val syncedPos = if (playing)
        anchorPos + (tickNow - anchorAt).coerceAtLeast(0L)
        else positionMs
    val active = lines.indexOfLast { it.first <= syncedPos }
    // Select-lines share: the player's bottom share button
    // (lyrics open) enters picking with the current line
    // preselected (iOS); taps then pick (never seek),
    // Cancel / Share N bar below. No Synced/Plain selector,
    // no hint row, no share pill inside the panel (iOS
    // panel is lines only; synced wins when present).
    val showSynced = lines.isNotEmpty()
    var selecting by remember(track.videoId) {
        mutableStateOf(false) }
    var pick by remember(track.videoId) {
        mutableStateOf<Set<Int>>(emptySet()) }
    LaunchedEffect(shareRequest) {
        if (shareRequest <= 0 || lines.isEmpty())
            return@LaunchedEffect
        // Preselect current line only (iOS LyricsPicker
        // initialSelected = [current]); tap extends the
        // passage up to 6 lines (iOS maxLines).
        var start = maxOf(0, active)
        while (start < lines.size &&
            lines[start].second.isBlank()) start++
        val seed = mutableSetOf<Int>()
        var j = start
        while (j < lines.size && seed.size < 1 &&
            lines[j].second.isNotBlank()) {
            seed += j; j++
        }
        pick = seed
        selecting = true
    }
    LaunchedEffect(active, selecting) {
        // While picking the list stays put (web parity): auto-
        // follow would yank it away from the line being picked.
        if (!selecting && active > 2)
            runCatching { listState.animateScrollToItem(active - 2) }
    }

    // One-time hint, same as iOS: gone after the first lyric tap.
    val ctx = LocalContext.current
    var seekHintSeen by remember {
        mutableStateOf(ctx.getSharedPreferences("themis",
            android.content.Context.MODE_PRIVATE)
            .getBoolean("lyricSeekHintSeen", false)) }
    var meaningHintSeen by remember {
        mutableStateOf(ctx.getSharedPreferences("themis",
            android.content.Context.MODE_PRIVATE)
            .getBoolean("lyricMeaningHintSeen", false)) }
    fun markMeaningHintSeen() {
        if (!meaningHintSeen) {
            meaningHintSeen = true
            ctx.getSharedPreferences("themis",
                android.content.Context.MODE_PRIVATE)
                .edit().putBoolean("lyricMeaningHintSeen", true)
                .apply()
        }
    }

    Column(Modifier.fillMaxSize().testTag("np_lyrics_panel")) {
        if (status.isNotBlank()) Text(status, color = Dim,
            modifier = Modifier.fillMaxWidth())
        if (selecting) Text("Tap lines in order — one passage, up to 6 lines (${pick.size} picked). ${track.title} · ${track.displayArtist}",
            color = Dim, fontSize = 13.sp,
            modifier = Modifier.fillMaxWidth()
                .padding(bottom = 8.dp)
                .testTag("np_lyrics_pick_hint"))
        if (showSynced) {
            LazyColumn(state = listState,
                modifier = Modifier.weight(1f).fillMaxWidth()
                    .testTag("np_lyrics_list"),
                contentPadding = PaddingValues(bottom = 24.dp)) {
                itemsIndexed(lines) { i, (startMs, text) ->
                    val meaning = meanings.getOrNull(i)
                    Column(
                        Modifier.fillMaxWidth()
                            // Exclusive, like iPhone
                            // NowPlaying:948 LongPress.exclusively
                            // (before: Tap): hold = meaning, tap =
                            // seek+play. combinedClickable never
                            // fires the tap after a hold, so
                            // releasing a meaning cannot seek back
                            // to that line.
                            .then(if (selecting && i in pick)
                                Modifier.clip(
                                    RoundedCornerShape(12.dp))
                                    .background(Color.White
                                        .copy(alpha = 0.14f))
                                else Modifier)
                            .combinedClickable(
                                onClick = {
                                    if (selecting) {
                                        // Picking: tap picks,
                                        // never seeks.
                                        if (text.isNotBlank())
                                            pick = toggleLyricPick(
                                                pick, i)
                                    } else {
                                    if (!seekHintSeen) {
                                        seekHintSeen = true
                                        ctx.getSharedPreferences(
                                            "themis",
                                            android.content.Context
                                                .MODE_PRIVATE)
                                            .edit()
                                            .putBoolean(
                                                "lyricSeekHintSeen",
                                                true).apply()
                                    }
                                    onSeekPlay(startMs)
                                    }
                                },
                                onLongClick = {
                                    if (!selecting &&
                                        meaning != null) {
                                        expandedMeaning =
                                            if (expandedMeaning == i)
                                                null else i
                                        markMeaningHintSeen()
                                    }
                                },
                            )
                            .padding(vertical = 7.dp,
                                horizontal = if (selecting)
                                    10.dp else 0.dp)
                            .testTag("np_lyric_line_$i"),
                    ) {
                        Row(Modifier.fillMaxWidth(),
                            verticalAlignment =
                                Alignment.Top) {
                            Text(
                                text,
                                // Solid Dim, never alpha:
                                // 55% measured ~3.3:1.
                                color = when {
                                    selecting && i in pick ->
                                        Color.White
                                    selecting -> Dim
                                    i == active -> Color.White
                                    else -> Dim
                                },
                                // Bundle195: text lower --
                                // iOS sizes exact (18 inactive
                                // / 24 active, was 20/24).
                                fontSize = if (!selecting &&
                                    i == active) 24.sp else 18.sp,
                                lineHeight = 27.sp,
                                fontWeight = if (i == active ||
                                    (selecting && i in pick))
                                    FontWeight.Bold
                                else FontWeight.Medium,
                                modifier = Modifier.weight(1f),
                            )
                            // A line with a meaning says so
                            // (iPhone info mark, 44pt hit area).
                            if (!selecting && meaningOn &&
                                meaning != null &&
                                expandedMeaning != i) {
                                // Android207: clear gap so
                                // wrapped words never touch
                                // or cover the meaning icon;
                                // icon top-aligned with the
                                // first lyric line.
                                Spacer(Modifier.width(8.dp))
                                Box(
                                    Modifier.padding(top = 2.dp)
                                        .touch48()
                                        .buttonSemantics(
                                            "Show meaning")
                                        .clickable {
                                            expandedMeaning = i
                                            markMeaningHintSeen()
                                        }
                                        .testTag(
                                            "lyric_meaning_$i"),
                                    Alignment.Center,
                                ) {
                                    Box(
                                        Modifier.size(18.dp)
                                            .border(1.dp,
                                                Dim.copy(
                                                    alpha = 0.7f),
                                                CircleShape),
                                        Alignment.Center,
                                    ) {
                                        Text("i", color = Dim,
                                            fontSize = 11.sp,
                                            fontWeight =
                                                FontWeight.Bold)
                                    }
                                }
                            }
                        }
                        if (!selecting && translateOn) {
                            translations.getOrNull(i)?.let { tr ->
                                Text(tr, color = Dim, fontSize = 14.sp,
                                    modifier = Modifier
                                        .padding(top = 2.dp)
                                        .testTag(
                                            "lyric_translation_$i"))
                            }
                        }
                        if (!selecting && meaningOn &&
                            meaning != null &&
                            expandedMeaning == i) {
                            Text(buildString {
                                append("MEANING")
                                meaningModel?.let {
                                    append(" · $it") }
                                meaningConfidence?.let {
                                    val pct = if (it <= 1.0)
                                        (it * 100).toInt()
                                    else it.toInt()
                                    append(" · $pct% confidence")
                                }
                            }, color = Dim,
                                fontSize = 11.sp,
                                fontWeight = FontWeight.Medium,
                                modifier = Modifier
                                    .padding(top = 4.dp))
                            Text(meaning, color = Dim,
                                fontSize = 14.sp,
                                modifier = Modifier
                                    .testTag(
                                        "lyric_meaning_text_$i"))
                        }
                    }
                }
            }
        } else if (plain != null) {
            // Plain (untimed) lyrics: no line picker, web parity
            // (share entry hidden there too); the share-sheet
            // swipe still makes a lyrics poster from the text.
            Text(plain!!, color = Color.White.copy(alpha = 0.85f),
                fontSize = 17.sp, lineHeight = 26.sp,
                modifier = Modifier.weight(1f).fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .testTag("np_lyrics_plain"))
        }
        if (selecting) Row(
            Modifier.fillMaxWidth().padding(top = 10.dp),
            horizontalArrangement =
                Arrangement.spacedBy(10.dp)) {
            Box(Modifier.weight(1f).height(46.dp)
                .clip(RoundedCornerShape(99.dp))
                .background(Highlight)
                .clickable {
                    selecting = false; pick = emptySet()
                }
                .testTag("np_lyrics_pick_cancel"),
                Alignment.Center) {
                Text("Cancel", color = Color.White,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Medium)
            }
            val n = pick.size
            Box(Modifier.weight(1.6f).height(46.dp)
                .clip(RoundedCornerShape(99.dp))
                .background(if (n == 0)
                    Color.White.copy(alpha = 0.25f)
                    else Color.White)
                .clickable(enabled = n > 0) {
                    val chosen = pick.sorted()
                        .map { lines[it].second }
                        .filter { it.isNotBlank() }
                    selecting = false; pick = emptySet()
                    if (chosen.isNotEmpty())
                        onShareLines(chosen)
                }
                .testTag("np_lyrics_pick_share"),
                Alignment.Center) {
                Text(if (n == 0) "Pick a line"
                    else "Share $n line" +
                        if (n == 1) "" else "s",
                    color = Color.Black, fontSize = 14.sp,
                    fontWeight = FontWeight.Bold)
            }
        }
    }
}
