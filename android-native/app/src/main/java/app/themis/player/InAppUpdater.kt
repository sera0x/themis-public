package app.themis.player

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/**
 * 0.5.56 silent in-app updater. The old flow handed the APK
 * URL to the browser: download notification, browser UI,
 * then the system installer -- visible background stuff.
 * Now THEMIS downloads the APK itself into cacheDir (in-app
 * progress only, no browser, no download notification),
 * verifies it, and installs through PackageInstaller.
 *
 * Verification, never blind-install:
 *  - sha256 from update.json must match the downloaded file
 *  - archive package must be app.themis.player
 *  - archive versionCode must equal the manifest code and
 *    be newer than the installed build
 *  - archive signer cert digest must equal the installed
 *    app's signer digest
 *
 * Honest limit (platform, not a choice): truly silent
 * (zero confirmation) needs API 31+ AND THEMIS as
 * installer-of-record for itself. The first self-update
 * (this build was installed via browser) shows one system
 * confirmation plus a one-time "install unknown apps"
 * grant; after THEMIS installs that update it becomes
 * installer-of-record and later updates install silently
 * via USER_ACTION_NOT_REQUIRED. Pre-API31 always confirms.
 */
sealed interface UpdateInstallState {
    data object Idle : UpdateInstallState
    data class Downloading(val progress: Float) :
        UpdateInstallState
    data object Verifying : UpdateInstallState
    data object Installing : UpdateInstallState
    data object NeedsPermission : UpdateInstallState
    data class Failed(val message: String) : UpdateInstallState
}

object InAppUpdater {
    var state by mutableStateOf<UpdateInstallState>(
        UpdateInstallState.Idle)
        private set

    fun reset() {
        if (state !is UpdateInstallState.Downloading &&
            state !is UpdateInstallState.Installing
        ) {
            state = UpdateInstallState.Idle
        }
    }

    fun canInstall(ctx: Context): Boolean =
        ctx.packageManager.canRequestPackageInstalls()

    /** One-time system grant screen for this app only. */
    fun openInstallPermission(ctx: Context) {
        runCatching {
            ctx.startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${ctx.packageName}"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        }
    }

    suspend fun downloadAndInstall(
        ctx: Context,
        update: AppUpdate,
    ) {
        if (state is UpdateInstallState.Downloading ||
            state is UpdateInstallState.Installing
        ) {
            return
        }
        if (!canInstall(ctx)) {
            state = UpdateInstallState.NeedsPermission
            return
        }
        val result = withContext(Dispatchers.IO) {
            runCatching {
                state = UpdateInstallState.Downloading(0f)
                val file = download(ctx, update)
                state = UpdateInstallState.Verifying
                verify(ctx, update, file)
                state = UpdateInstallState.Installing
                install(ctx, file)
            }
        }
        result.onFailure { e ->
            state = UpdateInstallState.Failed(
                e.message?.takeIf { it.isNotBlank() }
                    ?: "Update failed. Try again.",
            )
        }
        // On success the installer takes over; the receiver
        // reports the final status. Keep Installing state
        // until then (process may be replaced by the update).
    }

    private fun download(ctx: Context, update: AppUpdate): File {
        val dir = File(ctx.cacheDir, "updates").apply { mkdirs() }
        val dest = File(dir, "themis-${update.versionCode}.apk")
        val tmp = File(dir, "themis-${update.versionCode}.part")
        val conn = (URL(update.url).openConnection()
            as HttpURLConnection).apply {
            connectTimeout = 15_000
            readTimeout = 30_000
            useCaches = false
            setRequestProperty("Cache-Control", "no-cache")
        }
        try {
            if (conn.responseCode != HttpURLConnection.HTTP_OK) {
                error("Download failed (server ${conn.responseCode})")
            }
            val total = conn.contentLengthLong
            // Size cap: a hostile/broken manifest must not fill
            // the phone. THEMIS APK is ~5MB; 80MB is generous.
            if (total > MAX_APK_BYTES) {
                error("Update file is too large")
            }
            var read = 0L
            conn.inputStream.use { input ->
                tmp.outputStream().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        output.write(buffer, 0, n)
                        read += n
                        if (read > MAX_APK_BYTES) {
                            error("Update file is too large")
                        }
                        if (total > 0) {
                            state = UpdateInstallState.Downloading(
                                (read.toFloat() / total)
                                    .coerceIn(0f, 1f),
                            )
                        }
                    }
                }
            }
        } finally {
            conn.disconnect()
        }
        if (tmp.length() <= 0L) error("Download was empty")
        if (dest.exists()) dest.delete()
        if (!tmp.renameTo(dest)) {
            tmp.copyTo(dest, overwrite = true)
            tmp.delete()
        }
        return dest
    }

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                digest.update(buffer, 0, n)
            }
        }
        return digest.digest().joinToString("") {
            "%02x".format(it)
        }
    }

    @Suppress("DEPRECATION")
    private fun signerDigests(
        pm: PackageManager,
        archivePath: String?,
    ): Set<String> {
        val flags = if (Build.VERSION.SDK_INT >=
            Build.VERSION_CODES.P
        ) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }
        val info = if (archivePath != null) {
            pm.getPackageArchiveInfo(archivePath, flags)
        } else {
            pm.getPackageInfo("app.themis.player", flags)
        } ?: return emptySet()
        val signatures = if (Build.VERSION.SDK_INT >=
            Build.VERSION_CODES.P
        ) {
            val signing = info.signingInfo ?: return emptySet()
            if (signing.hasMultipleSigners()) {
                signing.apkContentsSigners
            } else {
                signing.signingCertificateHistory
            }
        } else {
            info.signatures
        } ?: return emptySet()
        return signatures.map { signature ->
            MessageDigest.getInstance("SHA-256")
                .digest(signature.toByteArray())
                .joinToString("") { "%02x".format(it) }
        }.toSet()
    }

    private fun verify(ctx: Context, update: AppUpdate, file: File) {
        // sha256 from the manifest is mandatory: a manifest
        // without it (stale/hostile) never installs.
        val expectedSha = update.sha256.lowercase()
        if (expectedSha.isBlank()) {
            error("Update could not be verified. Try again later.")
        }
        if (sha256(file) != expectedSha) {
            file.delete()
            error("Download did not match. Try again.")
        }
        val pm = ctx.packageManager
        val archive = pm.getPackageArchiveInfo(file.absolutePath, 0)
            ?: error("Downloaded file is not a THEMIS update")
        if (archive.packageName != ctx.packageName) {
            error("Downloaded file is not THEMIS")
        }
        val archiveCode = if (Build.VERSION.SDK_INT >=
            Build.VERSION_CODES.P
        ) {
            archive.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            archive.versionCode.toLong()
        }
        if (archiveCode != update.versionCode ||
            archiveCode <= UpdateCheck.currentVersionCode(ctx)
        ) {
            error("Update version did not match")
        }
        // Manifest version name must match the APK inside, so
        // a mis-hosted file never installs under a false label.
        val archiveName = archive.versionName.orEmpty()
        if (archiveName.isNotBlank() &&
            update.version.isNotBlank() &&
            archiveName != update.version
        ) {
            error("Update version did not match")
        }
        val installedSigners = signerDigests(pm, null)
        val archiveSigners = signerDigests(pm, file.absolutePath)
        if (installedSigners.isEmpty() ||
            archiveSigners.isEmpty() ||
            installedSigners.intersect(archiveSigners).isEmpty()
        ) {
            error("Update signer did not match this app")
        }
    }

    private fun install(ctx: Context, file: File) {
        val installer = ctx.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(
            PackageInstaller.SessionParams.MODE_FULL_INSTALL,
        ).apply {
            setAppPackageName(ctx.packageName)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                // Silent when THEMIS is installer-of-record;
                // otherwise the system still asks once via
                // STATUS_PENDING_USER_ACTION.
                setRequireUserAction(
                    PackageInstaller.SessionParams
                        .USER_ACTION_NOT_REQUIRED,
                )
            }
        }
        params.setSize(file.length())
        val sessionId = installer.createSession(params)
        try {
            installer.openSession(sessionId).use { session ->
                file.inputStream().use { input ->
                    session.openWrite("themis.apk", 0, file.length())
                        .use { output ->
                            input.copyTo(output)
                            session.fsync(output)
                        }
                }
                val statusIntent = Intent(
                    ctx, UpdateInstallReceiver::class.java,
                ).setAction(ACTION_INSTALL_STATUS)
                val pending = PendingIntent.getBroadcast(
                    ctx, sessionId, statusIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or
                        PendingIntent.FLAG_MUTABLE,
                )
                session.commit(pending.intentSender)
            }
        } catch (e: Exception) {
            // Never leave a half-written session behind: it
            // holds staged bytes until the system reaps it.
            runCatching { installer.abandonSession(sessionId) }
            throw e
        }
    }

    const val ACTION_INSTALL_STATUS =
        "app.themis.player.UPDATE_INSTALL_STATUS"

    internal const val MAX_APK_BYTES = 80L * 1024 * 1024

    internal fun onInstallResult(
        status: Int,
        message: String?,
    ) {
        state = when (status) {
            PackageInstaller.STATUS_SUCCESS ->
                UpdateInstallState.Idle
            PackageInstaller.STATUS_PENDING_USER_ACTION ->
                UpdateInstallState.Installing
            else -> UpdateInstallState.Failed(
                message?.takeIf { it.isNotBlank() }
                    ?: "Install did not finish. Try again.",
            )
        }
    }
}

/** PackageInstaller status: one system confirmation the
 *  first time, silent after THEMIS is installer-of-record. */
class UpdateInstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(
            PackageInstaller.EXTRA_STATUS,
            PackageInstaller.STATUS_FAILURE,
        )
        if (status ==
            PackageInstaller.STATUS_PENDING_USER_ACTION
        ) {
            val confirm = if (Build.VERSION.SDK_INT >=
                Build.VERSION_CODES.TIRAMISU
            ) {
                intent.getParcelableExtra(
                    Intent.EXTRA_INTENT, Intent::class.java,
                )
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
            }
            if (confirm != null) {
                runCatching {
                    context.startActivity(
                        confirm.addFlags(
                            Intent.FLAG_ACTIVITY_NEW_TASK,
                        ),
                    )
                }
            }
            InAppUpdater.onInstallResult(status, null)
            return
        }
        InAppUpdater.onInstallResult(
            status,
            intent.getStringExtra(
                PackageInstaller.EXTRA_STATUS_MESSAGE,
            ),
        )
    }
}
