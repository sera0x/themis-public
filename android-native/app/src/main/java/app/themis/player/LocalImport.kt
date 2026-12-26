package app.themis.player

import android.content.Context
import android.content.SharedPreferences
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.StatFs
import android.provider.OpenableColumns
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.UUID

/**
 * Local file import (bundle183, Excel: "NOTHING imported aside
 * audio files"). Strict allowlist at every layer, each layer
 * independently able to reject, and a rejected file imports
 * nothing (no partial file, no record):
 *
 *  1. Picker only offers the exact audio MIME types below
 *     (never an audio wildcard, never a star wildcard).
 *     NOTE: Kotlin block comments nest, so a wildcard MIME
 *     written literally in this comment opens a nested comment
 *     and the file ends unclosed (build183/184 CI failure).
 *  2. Display-name extension in [LocalAudioValidator.ALLOWED_EXTENSIONS].
 *  3. ContentResolver MIME in the exact expected set for that
 *     extension (null / octet-stream / video wildcard reject).
 *  4. Size 8KB..100MB, fits free space with headroom, batch <= 50.
 *     The 100MB cap is re-enforced DURING the copy; the reported
 *     size is never trusted.
 *  5. Magic bytes match the extension.
 *  6. MediaExtractor on the copied temp file: at least one audio
 *     track, ZERO video (or any non-audio) tracks, extractor
 *     audio MIME compatible with the extension, duration
 *     1s..4h, sample rate > 0. A renamed video fails here even
 *     if it somehow passed everything above.
 *
 * Accepted files land in filesDir/local-imports/<sha256>.<ext>
 * (dedupe by hash), embedded art beside them as <sha256>.jpg,
 * records in SharedPreferences JSON like Downloads.kt. Playback
 * treats them as Track(id = videoId = "local:<sha256>") and
 * never sends that id to the server.
 */
object LocalAudioValidator {
    val ALLOWED_EXTENSIONS: Set<String> = setOf(
        "mp3", "m4a", "aac", "ogg", "opus", "flac", "wav")

    /** Exact picker MIME array. Order is the task's order. */
    val PICKER_MIME_TYPES: Array<String> = arrayOf(
        "audio/mpeg", "audio/mp4", "audio/x-m4a", "audio/aac",
        "audio/ogg", "audio/opus", "audio/flac", "audio/x-flac",
        "audio/wav", "audio/x-wav")

    /** Exact ContentResolver MIME set expected per extension.
     *  opus also accepts audio/ogg: many providers report an
     *  Ogg-Opus file that way, and the magic + extractor layers
     *  still have to prove OpusHead / audio/opus. */
    val MIME_BY_EXTENSION: Map<String, Set<String>> = mapOf(
        "mp3" to setOf("audio/mpeg"),
        "m4a" to setOf("audio/mp4", "audio/x-m4a"),
        "aac" to setOf("audio/aac"),
        "ogg" to setOf("audio/ogg"),
        "opus" to setOf("audio/opus", "audio/ogg"),
        "flac" to setOf("audio/flac", "audio/x-flac"),
        "wav" to setOf("audio/wav", "audio/x-wav"),
    )

    const val MIN_BYTES: Long = 8L * 1024
    const val MAX_BYTES: Long = 100L * 1024 * 1024
    const val MAX_BATCH: Int = 50
    const val MIN_DURATION_MS: Long = 1_000
    const val MAX_DURATION_MS: Long = 4L * 60 * 60 * 1000
    /** Free space kept spare after an import lands. */
    const val HEADROOM_BYTES: Long = 16L * 1024 * 1024

    /**
     * Extension of [displayName] when it is allowlisted, else
     * null. Only the FINAL extension counts, so "x.mp3.apk"
     * rejects here (apk), while "x.apk.mp3" passes this layer
     * and must still prove itself at magic + extractor.
     * Path separators, a missing/empty base ("..mp3", ".mp3")
     * and a trailing dot reject.
     */
    fun extensionOf(displayName: String?): String? {
        val name = displayName?.trim().orEmpty()
        if (name.isEmpty() || name.contains('/') ||
            name.contains('\\')) return null
        val dot = name.lastIndexOf('.')
        if (dot <= 0 || dot == name.length - 1) return null
        val base = name.substring(0, dot)
        if (base.isBlank() || base.endsWith('.')) return null
        val ext = name.substring(dot + 1).lowercase()
        return ext.takeIf { it in ALLOWED_EXTENSIONS }
    }

    /** Filename without its final extension (title fallback). */
    fun baseName(displayName: String?): String {
        val name = displayName?.trim().orEmpty()
        val dot = name.lastIndexOf('.')
        return if (dot > 0) name.substring(0, dot).trim()
        else name
    }

    /** Exact MIME match for [ext]. Parameters ("; codecs=opus")
     *  are stripped before the exact compare; the type itself
     *  must match character for character. */
    fun mimeMatches(ext: String, mime: String?): Boolean {
        val clean = mime?.substringBefore(';')?.trim()?.lowercase()
            ?: return false
        return clean in (MIME_BY_EXTENSION[ext] ?: emptySet())
    }

    /**
     * Named rejection reason for name+MIME, or null when both
     * pass. Returns the extension via [extensionOf] separately.
     */
    fun nameMimeRejection(displayName: String?,
                          mime: String?): String? {
        val ext = extensionOf(displayName)
            ?: return "not an audio file name"
        if (!mimeMatches(ext, mime)) return "not audio ($ext)"
        return null
    }

    /**
     * Named rejection for a KNOWN size, or null. Unknown size
     * (null / negative, provider did not report one) passes
     * here and is judged on the actual copied bytes instead.
     */
    fun sizeRejection(reportedBytes: Long?,
                      freeBytes: Long): String? {
        if (reportedBytes == null || reportedBytes < 0) {
            return if (freeBytes <= HEADROOM_BYTES + MIN_BYTES)
                "not enough space on this phone" else null
        }
        if (reportedBytes == 0L) return "empty file"
        if (reportedBytes < MIN_BYTES) return "too small to be a song"
        if (reportedBytes > MAX_BYTES) return "over 100 MB"
        if (reportedBytes + HEADROOM_BYTES > freeBytes)
            return "not enough space on this phone"
        return null
    }

    /** Named rejection for actual copied bytes, or null. */
    fun copiedSizeRejection(actualBytes: Long): String? = when {
        actualBytes <= 0L -> "empty file"
        actualBytes < MIN_BYTES -> "too small to be a song"
        actualBytes > MAX_BYTES -> "over 100 MB"
        else -> null
    }

    fun durationRejection(durationMs: Long?): String? = when {
        durationMs == null || durationMs < MIN_DURATION_MS ->
            "too short to be a song"
        durationMs > MAX_DURATION_MS -> "over 4 hours"
        else -> null
    }

    private fun ascii(head: ByteArray, from: Int, len: Int): String =
        if (head.size < from + len) ""
        else String(head, from, len, Charsets.US_ASCII)

    private fun containsAscii(head: ByteArray, needle: String,
                              limit: Int): Boolean {
        val n = needle.toByteArray(Charsets.US_ASCII)
        val end = minOf(head.size, limit) - n.size
        if (end < 0) return false
        for (i in 0..end) {
            var ok = true
            for (j in n.indices) {
                if (head[i + j] != n[j]) { ok = false; break }
            }
            if (ok) return true
        }
        return false
    }

    /**
     * Magic bytes for [ext] in the first bytes of the file.
     * [head] should carry at least the first 8KB when available
     * (Ogg page headers sit inside the first page).
     */
    fun magicMatches(ext: String, head: ByteArray): Boolean =
        when (ext) {
            "mp3" -> ascii(head, 0, 3) == "ID3" || isMpegFrameSync(head)
            "m4a" -> ascii(head, 4, 4) == "ftyp" &&
                ascii(head, 8, 4).trim() in setOf("M4A", "M4B")
            "aac" -> head.size >= 2 &&
                (head[0].toInt() and 0xFF) == 0xFF &&
                (head[1].toInt() and 0xF6) == 0xF0
            "ogg" -> ascii(head, 0, 4) == "OggS" &&
                containsAscii(head, "\u0001vorbis", 1024)
            "opus" -> ascii(head, 0, 4) == "OggS" &&
                containsAscii(head, "OpusHead", 1024)
            "flac" -> ascii(head, 0, 4) == "fLaC"
            "wav" -> ascii(head, 0, 4) == "RIFF" &&
                ascii(head, 8, 4) == "WAVE"
            else -> false
        }

    /** MPEG audio frame sync with sane layer/bitrate/rate bits,
     *  so a random 0xFFEx pair does not pass as an MP3. */
    private fun isMpegFrameSync(head: ByteArray): Boolean {
        if (head.size < 3) return false
        val b0 = head[0].toInt() and 0xFF
        val b1 = head[1].toInt() and 0xFF
        val b2 = head[2].toInt() and 0xFF
        if (b0 != 0xFF || (b1 and 0xE0) != 0xE0) return false
        val layer = (b1 shr 1) and 0x03
        if (layer == 0) return false
        val bitrate = (b2 shr 4) and 0x0F
        if (bitrate == 0 || bitrate == 15) return false
        val rate = (b2 shr 2) and 0x03
        return rate != 3
    }

    /**
     * MediaExtractor audio MIME compatible with [ext]. WAV
     * reports audio/raw (PCM) on Android; AAC-in-ADTS and M4A
     * both report audio/mp4a-latm, told apart by magic above.
     */
    fun extractorMimeMatches(ext: String, mime: String?): Boolean {
        val m = mime?.trim()?.lowercase() ?: return false
        return when (ext) {
            "mp3" -> m == "audio/mpeg" || m.startsWith("audio/mpeg-")
            "m4a", "aac" -> m == "audio/mp4a-latm" || m == "audio/mp4"
            "ogg" -> m == "audio/vorbis"
            "opus" -> m == "audio/opus"
            "flac" -> m == "audio/flac" || m == "audio/x-flac"
            "wav" -> m in setOf("audio/raw", "audio/wav",
                "audio/x-wav", "audio/vnd.wave")
            else -> false
        }
    }

    fun isLocalId(videoId: String?): Boolean =
        videoId?.startsWith("local:") == true &&
            videoId.removePrefix("local:")
                .matches(Regex("[0-9a-f]{64}"))
}

data class LocalImportRecord(
    val sha256: String,
    val ext: String,
    val title: String,
    val artist: String,
    val album: String? = null,
    val durationMs: Long,
    val sizeBytes: Long,
    val importedAt: Long = 0,
    val hasArt: Boolean = false,
) {
    val videoId: String get() = "local:$sha256"
}

data class LocalImportRejection(val name: String, val reason: String)

data class LocalImportSummary(
    val imported: Int = 0,
    val skippedDuplicates: Int = 0,
    val rejected: List<LocalImportRejection> = emptyList(),
) {
    /** Result-only status line for the Import screen. */
    fun statusLine(): String {
        val parts = mutableListOf<String>()
        if (imported > 0)
            parts += "$imported imported"
        if (skippedDuplicates > 0)
            parts += "$skippedDuplicates already here"
        if (rejected.isNotEmpty())
            parts += "${rejected.size} not imported"
        val head = if (parts.isEmpty()) "Nothing imported."
        else parts.joinToString(" · ") + "."
        if (rejected.isEmpty()) return head
        val reasons = rejected.take(3)
            .joinToString("; ") { "${it.name}: ${it.reason}" }
        val more = if (rejected.size > 3)
            " (+${rejected.size - 3} more)" else ""
        return "$head $reasons$more"
    }
}

object LocalImports {
    private const val PREFS = "themis_local_imports"
    private const val KEY_RECORDS = "records_v1"
    private const val MAX_ART_BYTES = 10L * 1024 * 1024

    private val _records =
        MutableStateFlow<List<LocalImportRecord>>(emptyList())
    val records: StateFlow<List<LocalImportRecord>> = _records

    private lateinit var prefs: SharedPreferences
    private lateinit var dir: File
    private var initialized = false
    private val lock = Any()

    fun init(context: Context) {
        synchronized(lock) {
            if (initialized) return
            initialized = true
            val app = context.applicationContext
            prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            dir = File(app.filesDir, "local-imports").apply { mkdirs() }
            // A .part is never a finished import; clear crash leftovers.
            dir.listFiles()?.filter { it.name.endsWith(".part") }
                ?.forEach { it.delete() }
            _records.value = repair(load())
            persistLocked()
        }
    }

    fun isLocal(videoId: String?): Boolean =
        LocalAudioValidator.isLocalId(videoId)

    private fun audioFile(rec: LocalImportRecord) =
        File(dir, "${rec.sha256}.${rec.ext}")

    private fun artFile(sha256: String) = File(dir, "$sha256.jpg")

    fun recordFor(videoId: String?): LocalImportRecord? {
        if (!isLocal(videoId)) return null
        val sha = videoId!!.removePrefix("local:")
        return _records.value.firstOrNull { it.sha256 == sha }
    }

    /** The imported audio for [videoId], or null. Playback
     *  checks this before Downloads and before the server. */
    fun localFile(videoId: String?): File? {
        if (!initialized) return null
        val rec = recordFor(videoId) ?: return null
        return audioFile(rec).takeIf { it.exists() && it.length() > 0 }
    }

    /** Embedded art saved beside the audio, as file:// for Coil. */
    fun coverUri(videoId: String?): String? {
        if (!initialized || !isLocal(videoId)) return null
        val f = artFile(videoId!!.removePrefix("local:"))
        return if (f.exists() && f.length() > 0)
            Uri.fromFile(f).toString() else null
    }

    fun trackOf(rec: LocalImportRecord): Track = Track(
        id = rec.videoId,
        videoId = rec.videoId,
        title = rec.title,
        artist = rec.artist,
        album = rec.album,
        durationMs = rec.durationMs,
        thumbnail = if (rec.hasArt) coverUri(rec.videoId) else null,
    )

    fun tracks(): List<Track> = _records.value.map { trackOf(it) }

    /** Remove one imported song: record + audio + art. */
    fun remove(videoIdOrSha: String) {
        if (!initialized) return
        val sha = videoIdOrSha.removePrefix("local:")
        val rec = synchronized(lock) {
            val found = _records.value.firstOrNull { it.sha256 == sha }
            _records.value = _records.value.filter { it.sha256 != sha }
            persistLocked()
            found
        }
        if (rec != null) audioFile(rec).delete()
        else dir.listFiles()
            ?.filter { it.name.startsWith("$sha.") }
            ?.forEach { it.delete() }
        artFile(sha).delete()
    }

    // ------------------------------------------------------------ import

    /**
     * Import [uris] one by one. Every file is validated in
     * full before it counts; a rejected file leaves nothing
     * behind. Files past the batch cap are rejected by name.
     */
    suspend fun importUris(context: Context,
                           uris: List<Uri>): LocalImportSummary =
        withContext(Dispatchers.IO) {
            init(context)
            var imported = 0
            var skipped = 0
            val rejected = mutableListOf<LocalImportRejection>()
            uris.forEachIndexed { index, uri ->
                val name = displayName(context, uri)
                if (index >= LocalAudioValidator.MAX_BATCH) {
                    rejected += LocalImportRejection(
                        name, "batch limit is " +
                            "${LocalAudioValidator.MAX_BATCH} files")
                    return@forEachIndexed
                }
                when (val r = importOne(context, uri, name)) {
                    is OneResult.Imported -> imported++
                    is OneResult.Duplicate -> skipped++
                    is OneResult.Rejected ->
                        rejected += LocalImportRejection(name, r.reason)
                }
            }
            LocalImportSummary(imported, skipped, rejected)
        }

    private sealed interface OneResult {
        data object Imported : OneResult
        data object Duplicate : OneResult
        data class Rejected(val reason: String) : OneResult
    }

    private fun displayName(context: Context, uri: Uri): String {
        val fromProvider = runCatching {
            context.contentResolver.query(
                uri, arrayOf(OpenableColumns.DISPLAY_NAME),
                null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val i = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (i >= 0) c.getString(i) else null
                } else null
            }
        }.getOrNull()
        return fromProvider?.takeIf { it.isNotBlank() }
            ?: uri.lastPathSegment?.substringAfterLast('/')
            ?: "file"
    }

    private fun reportedSize(context: Context, uri: Uri): Long? =
        runCatching {
            context.contentResolver.query(
                uri, arrayOf(OpenableColumns.SIZE),
                null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val i = c.getColumnIndex(OpenableColumns.SIZE)
                    if (i >= 0 && !c.isNull(i)) c.getLong(i) else null
                } else null
            }
        }.getOrNull()

    private fun freeBytes(): Long = runCatching {
        StatFs(dir.path).availableBytes
    }.getOrDefault(0L)

    private fun importOne(context: Context, uri: Uri,
                          name: String): OneResult {
        val resolver = context.contentResolver
        val mime = runCatching { resolver.getType(uri) }.getOrNull()
        LocalAudioValidator.nameMimeRejection(name, mime)?.let {
            return OneResult.Rejected(it)
        }
        val ext = LocalAudioValidator.extensionOf(name)!!
        LocalAudioValidator.sizeRejection(
            reportedSize(context, uri), freeBytes())?.let {
            return OneResult.Rejected(it)
        }

        val part = File(dir, "${UUID.randomUUID()}.part")
        try {
            // Copy with the cap enforced on actual bytes, hashing
            // as we go. Reported size is never trusted.
            val digest = MessageDigest.getInstance("SHA-256")
            var total = 0L
            val input = resolver.openInputStream(uri)
                ?: return OneResult.Rejected("could not read file")
            input.use { ins ->
                FileOutputStream(part).use { out ->
                    val buf = ByteArray(64 * 1024)
                    var sinceSpaceCheck = 0L
                    while (true) {
                        val n = ins.read(buf)
                        if (n < 0) break
                        total += n
                        if (total > LocalAudioValidator.MAX_BYTES)
                            return OneResult.Rejected("over 100 MB")
                        sinceSpaceCheck += n
                        if (sinceSpaceCheck >= 4L * 1024 * 1024) {
                            sinceSpaceCheck = 0
                            if (freeBytes() <=
                                LocalAudioValidator.HEADROOM_BYTES)
                                return OneResult.Rejected(
                                    "not enough space on this phone")
                        }
                        digest.update(buf, 0, n)
                        out.write(buf, 0, n)
                    }
                }
            }
            LocalAudioValidator.copiedSizeRejection(total)?.let {
                return OneResult.Rejected(it)
            }
            val sha = digest.digest()
                .joinToString("") { "%02x".format(it) }

            // Already imported: same bytes, skip (counted).
            synchronized(lock) {
                val existing = _records.value
                    .firstOrNull { it.sha256 == sha }
                if (existing != null &&
                    audioFile(existing).exists()) {
                    return OneResult.Duplicate
                }
            }

            val head = ByteArray(8192)
            val headLen = part.inputStream().use { it.read(head) }
                .coerceAtLeast(0)
            if (!LocalAudioValidator.magicMatches(
                    ext, head.copyOf(headLen)))
                return OneResult.Rejected("not really a $ext file")

            val probe = probeExtractor(part, ext)
            if (probe.reason != null)
                return OneResult.Rejected(probe.reason)

            val meta = readMetadata(part, name)
            val durationMs = meta.durationMs ?: probe.durationMs
            LocalAudioValidator.durationRejection(durationMs)?.let {
                return OneResult.Rejected(it)
            }

            val dest = File(dir, "$sha.$ext")
            if (dest.exists() && dest.length() == total) {
                // Orphan from a crash after rename, before the
                // record persisted: adopt the validated bytes.
                part.delete()
            } else {
                if (dest.exists()) dest.delete()
                if (!part.renameTo(dest)) {
                    part.copyTo(dest, overwrite = true)
                    part.delete()
                }
            }
            var hasArt = false
            val art = meta.art
            if (art != null && art.isNotEmpty() &&
                art.size <= MAX_ART_BYTES && isImageMagic(art)) {
                hasArt = runCatching {
                    artFile(sha).writeBytes(art); true
                }.getOrDefault(false)
            }
            val rec = LocalImportRecord(
                sha256 = sha, ext = ext,
                title = meta.title, artist = meta.artist,
                album = meta.album, durationMs = durationMs!!,
                sizeBytes = total,
                importedAt = System.currentTimeMillis(),
                hasArt = hasArt)
            synchronized(lock) {
                // Re-check under lock: a parallel import of the
                // same bytes may have landed while we copied.
                if (_records.value.any { it.sha256 == sha })
                    return OneResult.Duplicate
                _records.value = listOf(rec) + _records.value
                persistLocked()
            }
            return OneResult.Imported
        } catch (e: Exception) {
            return OneResult.Rejected(
                "could not import (${e.javaClass.simpleName})")
        } finally {
            // No partial imports: whatever happened, the .part
            // never survives this call.
            if (part.exists()) part.delete()
        }
    }

    private data class Probe(val reason: String?,
                             val durationMs: Long?)

    /** MediaExtractor gate on the copied temp file. */
    private fun probeExtractor(file: File, ext: String): Probe {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(file.absolutePath)
            var audioTracks = 0
            var durationMs: Long? = null
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME)
                when {
                    mime?.startsWith("video/") == true ->
                        return Probe("contains video", null)
                    mime?.startsWith("audio/") == true -> {
                        audioTracks++
                        if (!LocalAudioValidator
                                .extractorMimeMatches(ext, mime))
                            return Probe("not really a $ext file", null)
                        val rate = if (format.containsKey(
                                MediaFormat.KEY_SAMPLE_RATE))
                            format.getInteger(
                                MediaFormat.KEY_SAMPLE_RATE) else 0
                        if (rate <= 0)
                            return Probe("not a playable song", null)
                        if (format.containsKey(
                                MediaFormat.KEY_DURATION)) {
                            val us = format.getLong(
                                MediaFormat.KEY_DURATION)
                            if (us > 0) durationMs = us / 1000
                        }
                    }
                    else -> return Probe(
                        "contains more than audio", null)
                }
            }
            if (audioTracks == 0)
                return Probe("no audio in file", null)
            return Probe(null, durationMs)
        } catch (e: Exception) {
            return Probe("not a playable song", null)
        } finally {
            runCatching { extractor.release() }
        }
    }

    private data class Meta(val title: String, val artist: String,
                            val album: String?,
                            val durationMs: Long?,
                            val art: ByteArray?)

    private fun readMetadata(file: File, displayName: String): Meta {
        val fallbackTitle = LocalAudioValidator.baseName(displayName)
            .ifBlank { "Unknown" }
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(file.absolutePath)
            fun field(key: Int): String? = retriever
                .extractMetadata(key)?.trim()?.takeIf { it.isNotBlank() }
            val duration = field(
                MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull()?.takeIf { it > 0 }
            return Meta(
                title = field(
                    MediaMetadataRetriever.METADATA_KEY_TITLE)
                    ?: fallbackTitle,
                artist = field(
                    MediaMetadataRetriever.METADATA_KEY_ARTIST)
                    ?: field(MediaMetadataRetriever
                        .METADATA_KEY_ALBUMARTIST)
                    ?: "Unknown Artist",
                album = field(
                    MediaMetadataRetriever.METADATA_KEY_ALBUM),
                durationMs = duration,
                art = runCatching { retriever.embeddedPicture }
                    .getOrNull())
        } catch (e: Exception) {
            return Meta(fallbackTitle, "Unknown Artist", null,
                null, null)
        } finally {
            runCatching { retriever.release() }
        }
    }

    private fun isImageMagic(bytes: ByteArray): Boolean {
        if (bytes.size < 4) return false
        val b = { i: Int -> bytes[i].toInt() and 0xFF }
        val jpeg = b(0) == 0xFF && b(1) == 0xD8 && b(2) == 0xFF
        val png = b(0) == 0x89 && b(1) == 0x50 &&
            b(2) == 0x4E && b(3) == 0x47
        val webp = bytes.size >= 12 &&
            String(bytes, 0, 4, Charsets.US_ASCII) == "RIFF" &&
            String(bytes, 8, 4, Charsets.US_ASCII) == "WEBP"
        return jpeg || png || webp
    }

    // ------------------------------------------------------------ store

    private fun load(): List<LocalImportRecord> {
        val raw = prefs.getString(KEY_RECORDS, null)
            ?: return emptyList()
        val arr = runCatching { JSONArray(raw) }.getOrNull()
            ?: return emptyList()
        val out = ArrayList<LocalImportRecord>(arr.length())
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val sha = o.optString("sha256")
            val ext = o.optString("ext")
            val duration = o.optLong("duration_ms")
            if (!sha.matches(Regex("[0-9a-f]{64}")) ||
                ext !in LocalAudioValidator.ALLOWED_EXTENSIONS ||
                duration < LocalAudioValidator.MIN_DURATION_MS)
                continue
            out += LocalImportRecord(
                sha256 = sha, ext = ext,
                title = o.optString("title").ifBlank { "Unknown" },
                artist = o.optString("artist")
                    .ifBlank { "Unknown Artist" },
                album = o.optString("album").ifBlank { null },
                durationMs = duration,
                sizeBytes = o.optLong("size_bytes"),
                importedAt = o.optLong("imported_at"),
                hasArt = o.optBoolean("has_art"))
        }
        return out.distinctBy { it.sha256 }
            .sortedByDescending { it.importedAt }
    }

    /** Trust the disk: a record whose file is gone is dropped
     *  (and its art with it), never shown as a playable song. */
    private fun repair(records: List<LocalImportRecord>):
            List<LocalImportRecord> =
        records.filter { rec ->
            val f = audioFile(rec)
            val keep = f.exists() && f.length() > 0
            if (!keep) artFile(rec.sha256).delete()
            keep
        }.map { rec ->
            rec.copy(hasArt = rec.hasArt &&
                artFile(rec.sha256).let {
                    it.exists() && it.length() > 0 })
        }

    private fun persistLocked() {
        val arr = JSONArray()
        for (rec in _records.value) {
            arr.put(JSONObject().apply {
                put("sha256", rec.sha256)
                put("ext", rec.ext)
                put("title", rec.title)
                put("artist", rec.artist)
                put("album", rec.album ?: JSONObject.NULL)
                put("duration_ms", rec.durationMs)
                put("size_bytes", rec.sizeBytes)
                put("imported_at", rec.importedAt)
                put("has_art", rec.hasArt)
            })
        }
        prefs.edit().putString(KEY_RECORDS, arr.toString()).apply()
    }
}
