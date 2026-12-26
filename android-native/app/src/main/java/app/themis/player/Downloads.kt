package app.themis.player

import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.os.StatFs
import android.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import okhttp3.Call
import java.util.concurrent.TimeUnit
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.IOException

/**
 * Offline downloads, Inkmic pattern adapted to songs:
 * persisted records (queued|downloading|paused|error|done), a
 * 3-wide worker pool, pause keeps the partial file, resume/retry
 * continues it with an HTTP Range request, cancel and delete are
 * the same act (record + files dropped), and on reopen the store
 * repairs itself from what is actually on disk -- a "done" song
 * whose file vanished demotes to error, a song that was queued or
 * downloading when the process died goes back to queued and the
 * queue resumes by itself.
 *
 * Audio is PHONE FIRST, like playback (0.4.2): OnDeviceResolver
 * resolves on this phone and bytes come straight from googlevideo
 * on the phone's IP, re-resolved fresh on every attempt so an
 * expired signed URL never poisons a retry (Range resume against
 * the fresh URL). The server proxy (Api.audioUrl) is fallback only:
 * its yt-dlp resolve runs on the VPS, YouTube bot-walls that
 * datacenter IP, and every /audio answered 502 while the same song
 * played fine phone-first (2026-12-19).
 */
enum class DownloadStatus { QUEUED, DOWNLOADING, PAUSED, ERROR, DONE }

data class DownloadRecord(
    val track: Track,
    val status: DownloadStatus,
    val bytesDownloaded: Long = 0,
    val totalBytes: Long = 0,
    val error: String = "",
    val queuedAt: Long = 0,
    val downloadedAt: Long = 0,
    val updatedAt: Long = 0,
) {
    val key: String get() = track.videoId ?: track.id
    val percent: Int get() = when {
        status == DownloadStatus.DONE -> 100
        totalBytes > 0 -> ((bytesDownloaded * 100) / totalBytes)
            .toInt().coerceIn(0, 100)
        else -> 0
    }
}

object Downloads {
    private const val TAG = "ThemisDownloads"
    private const val PREFS = "themis_downloads"
    private const val KEY_RECORDS = "records_v1"
    /** Inkmic DL_CONCURRENCY: three songs at once, never more. */
    private const val CONCURRENCY = 3

    private val _records = MutableStateFlow<List<DownloadRecord>>(emptyList())
    val records: StateFlow<List<DownloadRecord>> = _records

    private lateinit var prefs: SharedPreferences
    private lateinit var appContext: Context
    private lateinit var dir: File
    private var initialized = false

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** Api.client with a 45s read timeout: a stalled transfer
     *  fails into the bounded retry (partial kept) instead of
     *  hanging at one percent for the shared client's 90s. */
    private val downloadClient by lazy {
        Api.client.newBuilder()
            .readTimeout(45, TimeUnit.SECONDS).build()
    }
    private val gate = Semaphore(CONCURRENCY)
    private val lock = Any()
    private val running = mutableMapOf<String, Job>()
    private val calls = mutableMapOf<String, Call>()

    fun init(context: Context) {
        synchronized(lock) {
            if (initialized) return
            initialized = true
            val app = context.applicationContext
            appContext = app
            OnDeviceResolver.init(app)
            Api.init(app)
            prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            dir = File(app.filesDir, "downloads").apply { mkdirs() }
            _records.value = repair(load())
            persistLocked()
        }
        // Resume on reopen: anything left queued (or mid-download
        // when the process died) picks up where its .part stopped.
        process()
    }

    // ------------------------------------------------------------ files

    private fun safeName(key: String): String =
        key.replace(Regex("[^A-Za-z0-9._-]"), "_")

    private fun audioFile(key: String) = File(dir, safeName(key) + ".m4a")
    private fun partFile(key: String) = File(dir, safeName(key) + ".m4a.part")
    private fun coverFileRaw(key: String) = File(dir, safeName(key) + ".jpg")

    /** The downloaded audio for [videoId], or null. Playback checks
     *  this first, so a downloaded song plays with no network. */
    fun localFile(videoId: String?): File? {
        if (!initialized || videoId.isNullOrBlank()) return null
        val rec = recordFor(videoId) ?: return null
        if (rec.status != DownloadStatus.DONE) return null
        return audioFile(videoId).takeIf { it.exists() && it.length() > 0 }
    }

    fun isDownloaded(videoId: String?): Boolean = localFile(videoId) != null

    /** Local cover art saved beside the audio, as a file:// uri for
     *  Coil; null when the cover fetch never landed. */
    fun coverUri(videoId: String?): String? {
        if (!initialized || videoId.isNullOrBlank()) return null
        val f = coverFileRaw(videoId)
        return if (f.exists() && f.length() > 0) Uri.fromFile(f).toString()
        else null
    }

    fun recordFor(videoId: String?): DownloadRecord? {
        if (videoId.isNullOrBlank()) return null
        return _records.value.firstOrNull { it.key == videoId }
    }

    /** Bytes the downloads folder actually holds (done + partial). */
    fun storageBytes(): Long {
        if (!initialized) return 0
        return dir.listFiles()?.sumOf { it.length() } ?: 0
    }

    fun freeBytes(): Long {
        if (!initialized) return 0
        return runCatching { StatFs(dir.path).availableBytes }
            .getOrDefault(0)
    }

    // ------------------------------------------------------------ queue

    /** Queue one song. Already done/queued/downloading is a no-op;
     *  paused/error re-queues (resume keeps the partial file). */
    fun enqueue(track: Track): Boolean {
        // Imported local files are already on this phone.
        if (LocalImports.isLocal(track.videoId)) return false
        if (!initialized || !track.playable) return false
        val key = track.videoId ?: return false
        synchronized(lock) {
            val existing = _records.value.firstOrNull { it.key == key }
            when (existing?.status) {
                DownloadStatus.DONE -> return false
                DownloadStatus.QUEUED, DownloadStatus.DOWNLOADING -> {
                    // Wedge check (iOS scheduler parity): a queued/
                    // downloading record with NO live job can never move
                    // (job died on a non-IO exception, claim lost). A
                    // re-tap heals it instead of no-opping forever at 0%.
                    if (existing.key in running) return false
                    updateLocked(existing.copy(
                        status = DownloadStatus.QUEUED, error = "",
                        updatedAt = System.currentTimeMillis()))
                }
                DownloadStatus.PAUSED, DownloadStatus.ERROR -> {
                    updateLocked(existing.copy(
                        status = DownloadStatus.QUEUED, error = "",
                        updatedAt = System.currentTimeMillis()))
                }
                null -> {
                    val now = System.currentTimeMillis()
                    _records.value = _records.value + DownloadRecord(
                        track = track, status = DownloadStatus.QUEUED,
                        bytesDownloaded = partFile(key).length(),
                        queuedAt = now, updatedAt = now)
                    persistLocked()
                }
            }
        }
        process()
        return true
    }

    /** Bulk download (playlist / liked / mix). Sequential enqueue
     *  keeps queue order = list order, like Inkmic. Returns how
     *  many songs were newly queued or resumed. */
    fun enqueueAll(tracks: List<Track>): Int =
        tracks.count { enqueue(it) }

    fun pause(key: String) {
        synchronized(lock) {
            val rec = _records.value.firstOrNull { it.key == key } ?: return
            if (rec.status != DownloadStatus.DOWNLOADING &&
                rec.status != DownloadStatus.QUEUED) return
            updateLocked(rec.copy(
                status = DownloadStatus.PAUSED,
                bytesDownloaded = partFile(key).length(),
                updatedAt = System.currentTimeMillis()))
        }
        calls[key]?.cancel()
    }

    /** Queue-pill pause: everything queued or in flight pauses;
     *  partial files stay for resume. */
    fun pauseAll() {
        val keys = synchronized(lock) {
            val active = _records.value.filter {
                it.status == DownloadStatus.DOWNLOADING ||
                    it.status == DownloadStatus.QUEUED
            }
            if (active.isEmpty()) return
            val now = System.currentTimeMillis()
            _records.value = _records.value.map { rec ->
                if (rec in active) rec.copy(
                    status = DownloadStatus.PAUSED,
                    bytesDownloaded = partFile(rec.key).length(),
                    updatedAt = now)
                else rec
            }
            persistLocked()
            active.map { it.key }
        }
        keys.forEach { calls[it]?.cancel() }
    }

    fun resume(key: String) {
        synchronized(lock) {
            val rec = _records.value.firstOrNull { it.key == key } ?: return
            if (rec.status != DownloadStatus.PAUSED &&
                rec.status != DownloadStatus.ERROR) return
            updateLocked(rec.copy(
                status = DownloadStatus.QUEUED, error = "",
                updatedAt = System.currentTimeMillis()))
        }
        process()
    }

    /** Queue-pill resume: paused songs re-queue. Failed songs stay
     *  failed until an explicit retry, so a dead network cannot
     *  spin the whole queue. */
    fun resumeAll() {
        synchronized(lock) {
            val now = System.currentTimeMillis()
            _records.value = _records.value.map { rec ->
                if (rec.status == DownloadStatus.PAUSED) rec.copy(
                    status = DownloadStatus.QUEUED, error = "",
                    updatedAt = now)
                else rec
            }
            persistLocked()
        }
        process()
    }

    fun retryFailed() {
        synchronized(lock) {
            val now = System.currentTimeMillis()
            _records.value = _records.value.map { rec ->
                if (rec.status == DownloadStatus.ERROR) rec.copy(
                    status = DownloadStatus.QUEUED, error = "",
                    updatedAt = now)
                else rec
            }
            persistLocked()
        }
        process()
    }

    /** Cancel and delete are the same act (Inkmic): drop the record
     *  and every file it owns. */
    fun remove(key: String) {
        synchronized(lock) {
            _records.value = _records.value.filter { it.key != key }
            persistLocked()
        }
        calls[key]?.cancel()
        // Synchronous: a re-download of the same song right after
        // delete must never race the old files disappearing.
        audioFile(key).delete()
        partFile(key).delete()
        coverFileRaw(key).delete()
    }

    fun removeAll() {
        val keys = synchronized(lock) {
            val ks = _records.value.map { it.key }
            _records.value = emptyList()
            persistLocked()
            ks
        }
        keys.forEach { calls[it]?.cancel() }
        dir.listFiles()?.forEach { it.delete() }
    }

    // ------------------------------------------------------------ worker

    /** Prune dead claims and re-queue records whose job is gone.
     *  General wedge fix: DOWNLOADING/QUEUED with no entry in
     *  [running] is unreachable by process() (it only starts QUEUED
     *  keys not in running, and enqueue no-opped on DOWNLOADING), so
     *  one dead job froze that song -- and its pill -- forever. */
    private fun healLocked() {
        val dead = running.filterValues { it.isCompleted }.keys
        dead.forEach { running.remove(it) }
        var changed = false
        _records.value = _records.value.map { rec ->
            if (rec.status == DownloadStatus.DOWNLOADING &&
                rec.key !in running) {
                changed = true
                rec.copy(status = DownloadStatus.QUEUED, error = "",
                    bytesDownloaded = partFile(rec.key).length(),
                    updatedAt = System.currentTimeMillis())
            } else rec
        }
        if (changed) persistLocked()
    }

    private fun process() {
        if (!initialized) return
        synchronized(lock) { healLocked() }
        val queued = synchronized(lock) {
            _records.value.filter {
                it.status == DownloadStatus.QUEUED && it.key !in running
            }
        }
        for (rec in queued) {
            // Claim the slot before launching so a concurrent
            // process() can never double-start the same song.
            val claim = Job()
            val claimed = synchronized(lock) {
                if (rec.key in running) false
                else { running[rec.key] = claim; true }
            }
            if (!claimed) continue
            lateinit var job: Job
            job = scope.launch {
                try {
                    gate.withPermit { downloadOne(rec.key) }
                } finally {
                    synchronized(lock) {
                        if (running[rec.key] === claim ||
                            running[rec.key] === job) {
                            running.remove(rec.key)
                        }
                    }
                    process()
                }
            }
            synchronized(lock) {
                if (running[rec.key] === claim) running[rec.key] = job
            }
        }
    }

    /** One song, iOS retry contract: a transient failure (cold
     *  resolve 502, non-audio error body, dropped connection,
     *  interrupted body) is NOT terminal -- it retries up to 3
     *  times with 2/5/10s backoff, partial file kept, state stays
     *  DOWNLOADING so the queue pill / row bar never blink closed
     *  between attempts. Only a 401 (sign in again) or the last
     *  retry lands in ERROR. Before this, the first cold failure
     *  was terminal: tap Retry, pill expanded, download failed
     *  instantly again, pill closed -- "expands quickly and
     *  closes". Each attempt also warms the server file first
     *  (prepare download=1, like iOS startTask). */
    private suspend fun downloadOne(key: String) {
        val backoffMs = longArrayOf(2_000, 5_000, 10_000)
        var attempt = 0
        while (true) {
            val error = try {
                downloadAttempt(key)
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                // Anything downloadAttempt did not convert (disk full,
                // rename, JSON) used to kill the job and leave the
                // record DOWNLOADING with no worker: wedged forever.
                Log.w(TAG, "attempt crashed key=$key", e)
                e.message?.takeIf { it.isNotBlank() } ?: "Download failed"
            } ?: return
            if (attempt >= backoffMs.size) {
                fail(key, error)
                return
            }
            Log.i(TAG, "retry key=$key attempt=${attempt + 1} $error")
            delay(backoffMs[attempt])
            attempt++
            // Paused/cancelled during the backoff: their state
            // already says so; never resurrect behind the user.
            if (!stillDownloading(key)) return
        }
    }

    /** A single transfer attempt. Returns null when the song is
     *  done, paused, removed, or terminally failed (401, already
     *  recorded); returns the error message for a transient
     *  failure the caller may retry, record still DOWNLOADING. */
    private fun downloadAttempt(key: String): String? {
        val rec = synchronized(lock) {
            val cur = _records.value.firstOrNull { it.key == key }
                ?: return null
            if (cur.status != DownloadStatus.QUEUED &&
                cur.status != DownloadStatus.DOWNLOADING) return null
            val started = cur.copy(
                status = DownloadStatus.DOWNLOADING, error = "",
                bytesDownloaded = partFile(key).length(),
                updatedAt = System.currentTimeMillis())
            updateLocked(started)
            started
        }
        val videoId = rec.track.videoId ?: key
        var restartedFresh = false
        while (true) {
            val part = partFile(key)
            val have = part.length()
            // Phone-first fresh resolve per attempt; proxy fallback.
            val direct = if (::appContext.isInitialized)
                OnDeviceResolver.resolveBlocking(appContext, videoId, Api.quality)
            else null
            if (direct == null) Api.prepareDownload(videoId)
            val req = Request.Builder()
                .url(direct?.url ?: Api.audioUrl(videoId))
                .header("Accept", "audio/*")
                .apply {
                    direct?.headers?.forEach { (k, v) -> header(k, v) }
                    if (have > 0) header("Range", "bytes=$have-")
                }
                .build()
            val call = downloadClient.newCall(req)
            synchronized(lock) { calls[key] = call }
            try {
                call.execute().use { resp ->
                    when {
                        resp.code == 401 -> {
                            Api.onUnauthorized()
                            fail(key, "Sign in again to download")
                            return null
                        }
                        resp.code == 416 && have > 0 && !restartedFresh -> {
                            // Partial is longer than the stream the
                            // proxy now serves: it can never resume.
                            part.delete()
                            restartedFresh = true
                            return@use
                        }
                        !resp.isSuccessful -> {
                            if (direct != null &&
                                (resp.code == 403 || resp.code == 410)) {
                                OnDeviceResolver.evict(videoId, Api.quality)
                            }
                            return "Server answered ${resp.code}"
                        }
                    }
                    val body = resp.body ?: return "Empty response"
                    val type = body.contentType()?.toString().orEmpty()
                    if (type.startsWith("text/") ||
                        type.contains("json")) {
                        return "Server did not return audio"
                    }
                    // 206 = range honoured, append. 200 = proxy
                    // ignored the range, start the file over.
                    val append = resp.code == 206 && have > 0
                    val total = when {
                        resp.code == 206 -> parseRangeTotal(
                            resp.header("Content-Range"))
                            ?: (have + body.contentLength())
                                .takeIf { body.contentLength() > 0 }
                            ?: 0
                        body.contentLength() > 0 -> body.contentLength()
                        else -> 0
                    }
                    update(key) {
                        it.copy(totalBytes = total,
                            bytesDownloaded = if (append) have else 0)
                    }
                    var written = if (append) have else 0L
                    var lastReport = written
                    var lastPersist = System.currentTimeMillis()
                    body.byteStream().use { input ->
                        FileOutputStream(part, append).use { out ->
                            val buf = ByteArray(64 * 1024)
                            while (true) {
                                if (!stillDownloading(key)) return null
                                val n = input.read(buf)
                                if (n < 0) break
                                out.write(buf, 0, n)
                                written += n
                                if (written - lastReport >= 256 * 1024) {
                                    lastReport = written
                                    val now = System.currentTimeMillis()
                                    val persist =
                                        now - lastPersist >= 5_000
                                    if (persist) lastPersist = now
                                    update(key, persist) {
                                        it.copy(bytesDownloaded = written)
                                    }
                                }
                            }
                            out.flush()
                        }
                    }
                    if (!stillDownloading(key)) return null
                    // iOS finish floor: an error body saved as audio
                    // (the 0 MB "downloads") must never mark done.
                    if (written <= 100_000L ||
                        (total > 0 && written < total)) {
                        return "Download interrupted"
                    }
                    val dest = audioFile(key)
                    if (dest.exists()) dest.delete()
                    if (!part.renameTo(dest)) {
                        part.copyTo(dest, overwrite = true)
                        part.delete()
                    }
                    fetchCover(rec.track, key)
                    update(key) {
                        it.copy(
                            status = DownloadStatus.DONE, error = "",
                            bytesDownloaded = dest.length(),
                            totalBytes = dest.length(),
                            downloadedAt = System.currentTimeMillis(),
                            updatedAt = System.currentTimeMillis())
                    }
                    Log.i(TAG, "done key=$key bytes=${dest.length()}")
                    return null
                }
                // Only the 416 path falls through to here: loop once
                // more with a clean partial.
                if (!restartedFresh) return null
                restartedFresh = false
                if (!stillDownloading(key)) return null
            } catch (e: IOException) {
                // Pause/cancel cancels the call: the record already
                // says paused (or is gone), the .part stays for
                // resume. Anything else is a real failure with the
                // partial kept, so Retry resumes instead of
                // restarting from zero.
                if (stillDownloading(key)) {
                    // Stall/timeout/socket death: the cached URL
                    // may be IP-stale or refused past the probe;
                    // evict so the retry re-resolves fresh instead
                    // of replaying the same dead link (iOS Oasis
                    // class, 2026-12-19; 403/410 already evicted).
                    if (direct != null) {
                        OnDeviceResolver.evict(videoId, Api.quality)
                    }
                    return e.message?.takeIf { it.isNotBlank() }
                        ?: "Network error"
                }
                return null
            } finally {
                synchronized(lock) {
                    if (calls[key] === call) calls.remove(key)
                }
            }
        }
    }

    /** Cover art beside the audio so Downloads/mini-player art
     *  works offline. Decoration only: failure never fails the
     *  song download. */
    private fun fetchCover(track: Track, key: String) {
        val url = track.art(480) ?: return
        runCatching {
            val req = Request.Builder().url(url).build()
            downloadClient.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return
                val bytes = resp.body?.bytes() ?: return
                if (bytes.isNotEmpty()) coverFileRaw(key).writeBytes(bytes)
            }
        }
    }

    private fun parseRangeTotal(header: String?): Long? {
        // Content-Range: bytes 123-456/789
        val total = header?.substringAfterLast('/', "")
            ?.trim()?.toLongOrNull()
        return total?.takeIf { it > 0 }
    }

    private fun stillDownloading(key: String): Boolean =
        _records.value.firstOrNull { it.key == key }
            ?.status == DownloadStatus.DOWNLOADING

    private fun fail(key: String, message: String) {
        update(key) {
            if (it.status != DownloadStatus.DOWNLOADING) it
            else it.copy(
                status = DownloadStatus.ERROR, error = message,
                bytesDownloaded = partFile(key).length(),
                updatedAt = System.currentTimeMillis())
        }
        Log.i(TAG, "error key=$key $message")
    }

    // ------------------------------------------------------------ store

    private fun update(
        key: String, persist: Boolean = true,
        change: (DownloadRecord) -> DownloadRecord,
    ) {
        synchronized(lock) {
            val cur = _records.value.firstOrNull { it.key == key }
                ?: return
            val next = change(cur)
            if (next == cur) return
            _records.value = _records.value.map {
                if (it.key == key) next else it
            }
            if (persist) persistLocked()
        }
    }

    private fun updateLocked(next: DownloadRecord) {
        _records.value = _records.value.map {
            if (it.key == next.key) next else it
        }
        persistLocked()
    }

    private fun load(): List<DownloadRecord> {
        val raw = prefs.getString(KEY_RECORDS, null) ?: return emptyList()
        val arr = runCatching { JSONArray(raw) }.getOrNull()
            ?: return emptyList()
        val out = ArrayList<DownloadRecord>(arr.length())
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val trackJson = o.optJSONObject("track") ?: continue
            val track = runCatching { Track.from(trackJson) }
                .getOrNull() ?: continue
            if (track.videoId.isNullOrBlank()) continue
            val status = runCatching {
                DownloadStatus.valueOf(o.optString("status"))
            }.getOrDefault(DownloadStatus.ERROR)
            out += DownloadRecord(
                track = track, status = status,
                bytesDownloaded = o.optLong("bytes"),
                totalBytes = o.optLong("total"),
                error = o.optString("error"),
                queuedAt = o.optLong("queued_at"),
                downloadedAt = o.optLong("downloaded_at"),
                updatedAt = o.optLong("updated_at"),
            )
        }
        return out.distinctBy { it.key }
    }

    /** Trust the disk, not the flags (Inkmic repair): done with no
     *  file demotes to error; queued/downloading at load re-queues
     *  so the queue resumes on reopen; partial sizes re-read. */
    private fun repair(records: List<DownloadRecord>): List<DownloadRecord> =
        records.map { rec ->
            when (rec.status) {
                DownloadStatus.DONE -> {
                    val f = audioFile(rec.key)
                    if (f.exists() && f.length() > 0) rec.copy(
                        bytesDownloaded = f.length(),
                        totalBytes = f.length())
                    else rec.copy(
                        status = DownloadStatus.ERROR,
                        error = "Missing from storage",
                        bytesDownloaded = partFile(rec.key).length())
                }
                DownloadStatus.DOWNLOADING, DownloadStatus.QUEUED ->
                    rec.copy(
                        status = DownloadStatus.QUEUED, error = "",
                        bytesDownloaded = partFile(rec.key).length())
                DownloadStatus.PAUSED, DownloadStatus.ERROR -> rec.copy(
                    bytesDownloaded = partFile(rec.key).length())
            }
        }

    private fun persistLocked() {
        val arr = JSONArray()
        for (rec in _records.value) {
            arr.put(JSONObject().apply {
                put("track", rec.track.toJson())
                put("status", rec.status.name)
                put("bytes", rec.bytesDownloaded)
                put("total", rec.totalBytes)
                put("error", rec.error)
                put("queued_at", rec.queuedAt)
                put("downloaded_at", rec.downloadedAt)
                put("updated_at", rec.updatedAt)
            })
        }
        prefs.edit().putString(KEY_RECORDS, arr.toString()).apply()
    }
}

/** "3.4 MB" storage formatting (Inkmic fmtBytes). */
fun fmtBytes(bytes: Long): String {
    if (bytes < 1024) return "$bytes B"
    val units = listOf("KB", "MB", "GB")
    var size = bytes / 1024.0
    var unit = units[0]
    for (i in 1 until units.size) {
        if (size < 1024) break
        size /= 1024
        unit = units[i]
    }
    val text = if (size >= 100) Math.round(size).toString()
        else String.format(java.util.Locale.US, "%.1f", size)
    return "$text $unit"
}
