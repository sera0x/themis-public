package app.themis.player

import android.content.Context
import android.net.Uri
import android.os.Build
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.launch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * Android204 update popup. The old Settings button blindly opened
 * static/themis.apk with no version compare, so a stale file on the
 * server handed users a signer-conflicting downgrade. Now both the
 * launch check and the button fetch static/update.json (no-cache),
 * compare android.version_code against the installed build, and only
 * offer a download when the manifest is strictly newer. "Later"
 * snoozes that version for 24h (a still-newer version breaks through
 * the snooze). Any fetch/parse failure is silent on launch.
 */
data class AppUpdate(
    val version: String,
    val versionCode: Long,
    val url: String,
    // sha256 of the APK, mandatory for the in-app installer
    // (0.5.56); a manifest without it never installs.
    val sha256: String = "",
)

enum class UpdateCheckResult { NEWER, UP_TO_DATE, FAILED }

object UpdateCheck {
    /** Update waiting to be shown as a popup, if any. */
    var pending by mutableStateOf<AppUpdate?>(null)
        private set

    private const val SNOOZE_UNTIL = "update_snooze_until"
    private const val SNOOZE_CODE = "update_snooze_code"
    private const val SNOOZE_MS = 24L * 60 * 60 * 1000
    private const val LAST_CHECK = "update_last_check_ms"
    // Launch checks at most every 6h: update.json on every cold
    // boot competed with first paint for a popup that can wait.
    // Manual Settings checks always fetch.
    private const val CHECK_EVERY_MS = 6L * 60 * 60 * 1000

    fun currentVersionCode(ctx: Context): Long = runCatching {
        val info = ctx.packageManager.getPackageInfo(ctx.packageName, 0)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode
        else @Suppress("DEPRECATION") info.versionCode.toLong()
    }.getOrDefault(0L)

    fun currentVersionName(ctx: Context): String = runCatching {
        ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionName.orEmpty()
    }.getOrDefault("")

    /** Fetch + parse the manifest. Null on any failure (offline,
     *  non-200, malformed JSON, untrusted download URL). */
    suspend fun fetchLatest(): AppUpdate? = withContext(Dispatchers.IO) {
        runCatching {
            val conn = (URL("$BASE/static/update.json").openConnection()
                as HttpURLConnection).apply {
                connectTimeout = 8_000
                readTimeout = 8_000
                useCaches = false
                setRequestProperty("Cache-Control", "no-cache")
                setRequestProperty("Pragma", "no-cache")
            }
            try {
                if (conn.responseCode != HttpURLConnection.HTTP_OK) return@runCatching null
                val body = conn.inputStream.bufferedReader().use { it.readText() }
                val android = JSONObject(body).optJSONObject("android")
                    ?: return@runCatching null
                val code = android.optLong("version_code", 0L)
                val version = android.optStr("version")
                val url = android.optStr("url")
                val sha256 = android.optStr("sha256")
                // Only ever hand the installer a THEMIS-hosted APK.
                val uri = Uri.parse(url)
                if (code <= 0 || version.isBlank() ||
                    uri.scheme != "https" ||
                    (uri.host != PRIMARY_HOST && uri.host != FALLBACK_HOST)
                ) return@runCatching null
                AppUpdate(version, code, url, sha256)
            } finally {
                conn.disconnect()
            }
        }.getOrNull()
    }

    private fun isSnoozed(ctx: Context, update: AppUpdate): Boolean {
        val prefs = ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
        val until = prefs.getLong(SNOOZE_UNTIL, 0L)
        val code = prefs.getLong(SNOOZE_CODE, 0L)
        // Snoozed for this (or an older) version and still inside the
        // 24h window: stay quiet. A newer version than the snoozed
        // one shows immediately.
        return update.versionCode <= code && System.currentTimeMillis() < until
    }

    fun snooze(ctx: Context, update: AppUpdate) {
        ctx.getSharedPreferences("themis", Context.MODE_PRIVATE).edit()
            .putLong(SNOOZE_UNTIL, System.currentTimeMillis() + SNOOZE_MS)
            .putLong(SNOOZE_CODE, update.versionCode)
            .apply()
        if (pending?.versionCode == update.versionCode) pending = null
    }

    fun dismiss() { pending = null }

    /**
     * Compare the manifest against the installed build. When newer,
     * [pending] is set so [UpdatePopupHost] shows the popup (launch
     * checks honour the snooze; a manual Settings tap always shows).
     */
    suspend fun check(ctx: Context, manual: Boolean): UpdateCheckResult {
        val prefs = ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
        if (!manual && System.currentTimeMillis() -
                prefs.getLong(LAST_CHECK, 0L) < CHECK_EVERY_MS) {
            return UpdateCheckResult.UP_TO_DATE
        }
        val latest = fetchLatest() ?: return UpdateCheckResult.FAILED
        prefs.edit().putLong(LAST_CHECK, System.currentTimeMillis())
            .apply()
        if (latest.versionCode <= currentVersionCode(ctx)) {
            return UpdateCheckResult.UP_TO_DATE
        }
        if (manual || !isSnoozed(ctx, latest)) pending = latest
        return UpdateCheckResult.NEWER
    }
}

/** Launch check + popup. Mounted once at the app root.
 *  0.5.56: Update downloads + verifies + installs inside
 *  the app (InAppUpdater) -- no browser, no download
 *  notification. One system confirmation the first time,
 *  silent after THEMIS is installer-of-record. */
@Composable
fun UpdatePopupHost() {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    LaunchedEffect(Unit) {
        // Behind first paint: an update popup must not ambush
        // boot or queue ahead of home on a slow network.
        // Fail silent offline: check() swallows every failure.
        delay(8_000)
        runCatching { UpdateCheck.check(ctx, manual = false) }
    }
    val update = UpdateCheck.pending ?: return
    val installState = InAppUpdater.state
    // Returning from the one-time install-permission grant:
    // continue straight into the update instead of making
    // the user find and tap Update a second time.
    androidx.compose.runtime.DisposableEffect(update, installState) {
        val activity = ctx as? androidx.activity.ComponentActivity
        val observer = androidx.lifecycle.LifecycleEventObserver {
                _, event ->
            if (event == androidx.lifecycle.Lifecycle.Event.ON_RESUME &&
                InAppUpdater.state ==
                    UpdateInstallState.NeedsPermission &&
                InAppUpdater.canInstall(ctx)
            ) {
                scope.launch {
                    InAppUpdater.downloadAndInstall(ctx, update)
                }
            }
        }
        activity?.lifecycle?.addObserver(observer)
        onDispose { activity?.lifecycle?.removeObserver(observer) }
    }
    val busy = installState is UpdateInstallState.Downloading ||
        installState is UpdateInstallState.Verifying ||
        installState is UpdateInstallState.Installing
    AlertDialog(
        containerColor = ThemisAppearance.sheetFill(Color(0xFF242424)),
        shape = RoundedCornerShape(20.dp),
        titleContentColor = Color.White, textContentColor = Color(0xFFAAAAAA),
        onDismissRequest = {
            if (!busy) UpdateCheck.snooze(ctx, update)
        },
        title = { Text("New version available") },
        text = {
            Column {
                Text(
                    "THEMIS ${update.version} is ready. You're on " +
                        "${UpdateCheck.currentVersionName(ctx)}.",
                    color = Color(0xFFAAAAAA), fontSize = 14.sp,
                )
                Spacer(Modifier.height(6.dp))
                when (val st = installState) {
                    is UpdateInstallState.Downloading -> {
                        Text(
                            "Downloading inside THEMIS… " +
                                "${(st.progress * 100).toInt()}%",
                            color = Color(0xFFAAAAAA),
                            fontSize = 13.sp,
                        )
                        Spacer(Modifier.height(8.dp))
                        LinearProgressIndicator(
                            progress = { st.progress },
                            color = Color.White,
                            trackColor = Color(0xFF333333),
                        )
                    }
                    UpdateInstallState.Verifying -> Text(
                        "Checking the download…",
                        color = Color(0xFFAAAAAA), fontSize = 13.sp,
                    )
                    UpdateInstallState.Installing -> Text(
                        "Installing…",
                        color = Color(0xFFAAAAAA), fontSize = 13.sp,
                    )
                    UpdateInstallState.NeedsPermission -> Text(
                        "Allow THEMIS to install updates once, " +
                            "then tap Update again. After that, " +
                            "updates install inside the app.",
                        color = Color(0xFFAAAAAA), fontSize = 13.sp,
                    )
                    is UpdateInstallState.Failed -> Text(
                        st.message,
                        color = Color(0xFFAAAAAA), fontSize = 13.sp,
                    )
                    UpdateInstallState.Idle -> Text(
                        "Tap Update and it installs over this " +
                            "version, inside THEMIS.",
                        color = Color(0xFFAAAAAA), fontSize = 13.sp,
                    )
                }
            }
        },
        confirmButton = {
            TextButton(
                enabled = !busy,
                onClick = {
                    if (installState ==
                        UpdateInstallState.NeedsPermission
                    ) {
                        InAppUpdater.openInstallPermission(ctx)
                    } else {
                        scope.launch {
                            InAppUpdater.downloadAndInstall(
                                ctx, update)
                        }
                    }
                },
            ) {
                Text(
                    when {
                        busy -> "Updating…"
                        installState ==
                            UpdateInstallState.NeedsPermission ->
                            "Allow"
                        installState is
                            UpdateInstallState.Failed -> "Retry"
                        else -> "Update"
                    },
                    color = Color.White,
                )
            }
        },
        dismissButton = {
            TextButton(
                enabled = !busy,
                onClick = {
                    InAppUpdater.reset()
                    UpdateCheck.snooze(ctx, update)
                },
            ) {
                Text("Later", color = Color(0xFFAAAAAA))
            }
        },
    )
}
