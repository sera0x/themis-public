package app.themis.player

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.webkit.WebView
import android.webkit.WebViewClient
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import org.json.JSONTokener
import java.io.File
import java.net.URLDecoder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicReference
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock

/**
 * Player-JS cipher + n solver (0.5.19, Excel 2026-12-24).
 * Own implementation, patterns only -- no GPL code copied.
 *
 * How it works: fetch the embed page for the track, extract the
 * current /s/player/<id>/.../base.js path, download the player
 * JS, extract the decipher function (+ its helper object) and
 * the n-transform function with regexes, cache the extracted
 * snippets per player id (memory + cacheDir), and evaluate them
 * in a hidden WebView (evaluateJavascript on the main thread,
 * latch-bounded). signatureCipher (s/sp/url) is deciphered into
 * a playable URL; a plain URL's n= param is transformed when
 * possible and left untouched on any failure.
 *
 * Extraction generations, tried in order:
 *  G1 classic: `NAME=function(a){a=a.split("");...a.join("")}`
 *     with a helper object of reverse/splice/swap methods.
 *  G2 usage-site: the decipher/n function names are read from
 *     where the player itself calls them (encodeURIComponent(
 *     NAME(...)), NAME(decodeURIComponent(...)), .get("n"))&&
 *     (b=NAME[idx](b)), .set("n", NAME(...))), then their
 *     definitions (plain function or array element) are cut
 *     out with a balanced-brace scanner, plus one level of
 *     called-function / helper-object dependencies.
 *  G3 string-table: if G1/G2 miss (modern players hide string
 *     literals behind a lookup table, e.g. player e03ac44d
 *     probed 2026-12-24: 3.4 MB player_ias_tcl base.js where
 *     the classic sig/n regexes match 0), the largest string
 *     array in the player is parsed and TABLE[idx] / accessor
 *     calls are substituted back to quoted literals, then
 *     G1/G2 run again on the normalized text.
 *
 * Honest gap, named: extraction against the CURRENT player is
 * UNPROVEN. A rotated string table (obfuscator-style shuffle
 * IIFE), renamed call shapes, or dependencies deeper than one
 * level will make extraction or evaluation fail -- and every
 * failure here is a clean null/original-URL fallthrough counted
 * in diag (cipher seen/solved/failed, n-solved), never a faked
 * URL. There is still no BotGuard PoToken mint; this solver
 * only opens signatureCipher formats and transforms n.
 *
 * Deadline discipline: every network call, regex stage and
 * WebView evaluation is capped by the caller's resolve deadline;
 * lock waits are tryLock-bounded; a timed-out WebView is
 * destroyed and recreated next time. Nothing here hangs past
 * the deadline (an abandoned search/eval thread may finish in
 * the background, but the caller always returns on time).
 */
object CipherSolver {

    /** Extracted snippets for one player id. [decipherCall] /
     *  [nCall] are JS callee expressions ("Ab", "__nfn");
     *  the matching *Defs are the definitions to evaluate
     *  before calling. Either pair may be null (extraction
     *  failed for that half; the other half may still work). */
    data class Extracted(
        val playerId: String,
        val decipherDefs: String?,
        val decipherCall: String?,
        val nDefs: String?,
        val nCall: String?,
        val fetchedAt: Long,
    )

    private val SAFARI_UA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " +
        "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15"

    private val http = OkHttpClient.Builder()
        .connectTimeout(5, TimeUnit.SECONDS)
        .readTimeout(10, TimeUnit.SECONDS)
        .build()

    // Player cache: one current player, fresh for 12 h. A failed
    // extraction is negative-cached per player id for 30 min so
    // a ciphered track does not re-download 3.4 MB every resolve.
    private val playerLock = ReentrantLock()
    @Volatile private var cached: Extracted? = null
    @Volatile private var negativePlayerId: String = ""
    @Volatile private var negativeAt: Long = 0
    private val CACHE_FRESH_MS = 12 * 3_600_000L
    private val NEGATIVE_MS = 30 * 60_000L

    private fun remainMs(deadline: Long): Long =
        deadline - System.currentTimeMillis()

    // ---------------------------------------------------------------
    // Public entry points (blocking, loader thread, deadline-capped)
    // ---------------------------------------------------------------

    /** Decipher a signatureCipher value into a playable URL, or
     *  null on any failure (caller counts cipherFailed and falls
     *  through). The solved URL's n= is transform-attempted too. */
    fun solveSignatureCipher(ctx: Context, videoId: String,
                             signatureCipher: String,
                             deadline: Long): String? {
        val parts = parseSignatureCipher(signatureCipher) ?: return null
        val (sig, sp, url) = parts
        val player = ensurePlayer(ctx, videoId, deadline) ?: return null
        val defs = player.decipherDefs ?: return null
        val call = player.decipherCall ?: return null
        if (remainMs(deadline) < 600) return null
        val solved = eval(ctx, defs, call, sig, deadline) ?: return null
        if (!validDeciphered(sig, solved)) {
            Api.logProof("cipher solve rejected player=" +
                "${player.playerId} inLen=${sig.length} " +
                "outLen=${solved.length}")
            return null
        }
        val sep = if (url.contains('?')) "&" else "?"
        val withSig = "$url$sep$sp=$solved"
        return transformN(ctx, videoId, withSig, deadline)
    }

    /** Transform the n= param of a plain URL when possible.
     *  Any failure (no n, no player, extraction/eval/validation
     *  failure, deadline) returns the ORIGINAL url unchanged --
     *  an untransformed URL may be throttled but still plays;
     *  a wrongly transformed one would not. Counts nSolved in
     *  diag only on a validated, changed result. */
    fun transformN(ctx: Context, videoId: String, url: String,
                   deadline: Long): String {
        val m = Regex("""([?&]n=)([^&]+)""").find(url) ?: return url
        val rawN = m.groupValues[2]
        val n = runCatching {
            URLDecoder.decode(rawN, "UTF-8")
        }.getOrDefault(rawN)
        if (n.length < 4 || remainMs(deadline) < 800) return url
        val player = ensurePlayer(ctx, videoId, deadline) ?: return url
        val defs = player.nDefs ?: return url
        val call = player.nCall ?: return url
        if (remainMs(deadline) < 600) return url
        val out = eval(ctx, defs, call, n, deadline) ?: return url
        if (!validTransformedN(n, out)) return url
        PlaybackDiag.nSolved++
        Api.logProof("n transform ok player=${player.playerId} " +
            "inLen=${n.length} outLen=${out.length}")
        // out is validated URL-safe ([A-Za-z0-9._~=-]); '=' is
        // legal inside a query value after the first '='.
        return url.substring(0, m.range.first) + m.groupValues[1] +
            out + url.substring(m.range.last + 1)
    }

    /** s/sp/url out of a signatureCipher string. sp defaults to
     *  "signature" (the player's own default). Pure; proof-tested. */
    fun parseSignatureCipher(
        sc: String): Triple<String, String, String>? {
        var s: String? = null
        var sp: String? = null
        var url: String? = null
        for (part in sc.split('&')) {
            val eq = part.indexOf('=')
            if (eq <= 0) continue
            val k = part.substring(0, eq)
            val v = runCatching {
                URLDecoder.decode(part.substring(eq + 1), "UTF-8")
            }.getOrNull() ?: continue
            when (k) {
                "s" -> s = v
                "sp" -> sp = v
                "url" -> url = v
            }
        }
        val sig = s?.takeIf { it.isNotBlank() } ?: return null
        val link = url?.takeIf { it.startsWith("http") } ?: return null
        return Triple(sig, sp?.takeIf { it.isNotBlank() }
            ?: "signature", link)
    }

    internal fun validDeciphered(input: String, out: String): Boolean =
        out != input &&
            out.length >= input.length / 2 &&
            out.length <= input.length + 8 &&
            out.matches(Regex("""[A-Za-z0-9._~%=-]+"""))

    internal fun validTransformedN(input: String, out: String): Boolean =
        out != input && out.length in 4..200 &&
            out.matches(Regex("""[A-Za-z0-9._~=-]+"""))

    // ---------------------------------------------------------------
    // Player fetch + cache
    // ---------------------------------------------------------------

    private fun ensurePlayer(ctx: Context, videoId: String,
                             deadline: Long): Extracted? {
        cached?.let {
            if (System.currentTimeMillis() - it.fetchedAt <
                CACHE_FRESH_MS &&
                (it.decipherCall != null || it.nCall != null)) return it
        }
        if (remainMs(deadline) < 1_500) return cached
        val locked = try {
            playerLock.tryLock(
                maxOf(0L, minOf(remainMs(deadline) - 500, 15_000L)),
                TimeUnit.MILLISECONDS)
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt(); false
        }
        if (!locked) return cached
        try {
            // Re-check under the lock: another resolve may have
            // fetched while this one waited.
            cached?.let {
                if (System.currentTimeMillis() - it.fetchedAt <
                    CACHE_FRESH_MS &&
                    (it.decipherCall != null || it.nCall != null))
                    return it
            }
            return fetchPlayer(ctx, videoId, deadline)
        } finally {
            playerLock.unlock()
        }
    }

    private fun fetchPlayer(ctx: Context, videoId: String,
                            deadline: Long): Extracted? {
        val startedAt = System.currentTimeMillis()
        // 1. Embed page -> current player JS path.
        val embed = getText(
            "https://www.youtube.com/embed/$videoId",
            minOf(5_000L, remainMs(deadline))) ?: return cached
        val path = extractPlayerPath(embed) ?: run {
            Api.logProof("cipher: no player path in embed page")
            return cached
        }
        val playerId = path.split('/').getOrNull(3).orEmpty()
            .ifBlank { "unknown" }
        // Same player as the negative cache: extraction already
        // failed on it recently; do not re-download 3.4 MB.
        if (playerId == negativePlayerId &&
            System.currentTimeMillis() - negativeAt < NEGATIVE_MS) {
            return cached?.takeIf { it.playerId == playerId }
        }
        cached?.takeIf { it.playerId == playerId &&
            (it.decipherCall != null || it.nCall != null) }
            ?.let { return it }
        // 2. Disk cache for this player id.
        loadDisk(ctx, playerId)?.let {
            cached = it
            Api.logProof("cipher player $playerId from disk cache " +
                "decipher=${it.decipherCall != null} " +
                "n=${it.nCall != null}")
            return it
        }
        // 3. Download base.js (3.4 MB class). Needs enough
        // budget left to download + extract + evaluate.
        if (remainMs(deadline) < 3_000) return cached
        val js = getText("https://www.youtube.com$path",
            minOf(10_000L, remainMs(deadline) - 1_000),
            maxBytes = 10_000_000L) ?: return cached
        val extracted = extract(js, playerId, deadline)
        Api.logProof("cipher player $playerId js=${js.length} " +
            "decipher=${extracted.decipherCall != null} " +
            "n=${extracted.nCall != null} " +
            "ms=${System.currentTimeMillis() - startedAt}")
        if (extracted.decipherCall == null &&
            extracted.nCall == null) {
            // Clean failure: remember it, fall through. The next
            // player version (new id) retries immediately.
            negativePlayerId = playerId
            negativeAt = System.currentTimeMillis()
            return null
        }
        cached = extracted
        saveDisk(ctx, extracted)
        return extracted
    }

    /** /s/player/<id>/.../base.js out of an embed page, both the
     *  plain path shape and the "jsUrl":"..." JSON shape. */
    fun extractPlayerPath(embedHtml: String): String? {
        Regex("""(/s/player/[A-Za-z0-9_.\-]+/[^"'\s\\]+?/base\.js)""")
            .find(embedHtml)?.let { return it.groupValues[1] }
        Regex(""""jsUrl"\s*:\s*"([^"]+?/base\.js)"""")
            .find(embedHtml)?.let {
                val p = it.groupValues[1].replace("\\/", "/")
                val at = p.indexOf("/s/player/")
                if (at >= 0) return p.substring(at)
            }
        return null
    }

    private fun getText(url: String, timeoutMs: Long,
                        maxBytes: Long = 2_000_000L): String? {
        if (timeoutMs < 500) return null
        return runCatching {
            val call = http.newCall(Request.Builder().url(url)
                .header("User-Agent", SAFARI_UA)
                .header("Accept-Language", "en-US,en;q=0.9")
                .build())
            call.timeout().timeout(timeoutMs, TimeUnit.MILLISECONDS)
            call.execute().use { resp ->
                if (!resp.isSuccessful) return@use null
                val body = resp.body ?: return@use null
                if (body.contentLength() > maxBytes) return@use null
                body.string().takeIf { it.length <= maxBytes }
            }
        }.getOrNull()
    }

    private fun diskFile(ctx: Context, playerId: String): File? {
        if (!playerId.matches(Regex("""[A-Za-z0-9_\-]{1,64}""")))
            return null
        return File(ctx.cacheDir, "themis-cipher-$playerId.json")
    }

    private fun loadDisk(ctx: Context, playerId: String): Extracted? =
        runCatching {
            val f = diskFile(ctx, playerId) ?: return null
            if (!f.isFile) return null
            val o = JSONObject(f.readText())
            val at = o.optLong("fetchedAt", 0)
            if (System.currentTimeMillis() - at >= CACHE_FRESH_MS)
                return null
            Extracted(
                playerId = playerId,
                decipherDefs = o.optString("decipherDefs")
                    .ifBlank { null },
                decipherCall = o.optString("decipherCall")
                    .ifBlank { null },
                nDefs = o.optString("nDefs").ifBlank { null },
                nCall = o.optString("nCall").ifBlank { null },
                fetchedAt = at,
            ).takeIf { it.decipherCall != null || it.nCall != null }
        }.getOrNull()

    private fun saveDisk(ctx: Context, e: Extracted) {
        runCatching {
            val f = diskFile(ctx, e.playerId) ?: return
            f.writeText(JSONObject()
                .put("decipherDefs", e.decipherDefs ?: "")
                .put("decipherCall", e.decipherCall ?: "")
                .put("nDefs", e.nDefs ?: "")
                .put("nCall", e.nCall ?: "")
                .put("fetchedAt", e.fetchedAt).toString())
        }
    }

    // ---------------------------------------------------------------
    // Extraction (pure text work; proof-tested on synthetic players)
    // ---------------------------------------------------------------

    private val N = """[A-Za-z_$][A-Za-z0-9_$]*"""
    private val KEYWORDS = setOf(
        "function", "return", "if", "for", "while", "switch",
        "catch", "typeof", "new", "void", "delete", "in", "of",
        "decodeURIComponent", "encodeURIComponent", "parseInt",
        "parseFloat", "isNaN", "String", "Number", "Boolean",
        "Array", "Object", "Math", "JSON", "RegExp", "Error",
        "undefined", "eval",
    )

    fun extract(js: String, playerId: String,
                         deadline: Long): Extracted {
        var decipher = extractDecipher(js)
        var nFn = extractN(js)
        if ((decipher == null || nFn == null) &&
            remainMs(deadline) > 1_500) {
            // G3: string-table normalization, then retry the
            // missing half on the normalized text.
            val normalized = normalizeStringTable(js)
            if (normalized != null) {
                if (decipher == null)
                    decipher = extractDecipher(normalized)
                if (nFn == null) nFn = extractN(normalized)
            }
        }
        return Extracted(
            playerId = playerId,
            decipherDefs = decipher?.first,
            decipherCall = decipher?.second,
            nDefs = nFn?.first,
            nCall = nFn?.second,
            fetchedAt = System.currentTimeMillis(),
        )
    }

    /** (defs, call) for the decipher function, or null. */
    private fun extractDecipher(js: String): Pair<String, String>? {
        // G1 classic: header immediately before a=a.split("").
        for (splitMark in listOf(""".split("")""", ".split('')")) {
            var at = js.indexOf(splitMark)
            var tried = 0
            while (at >= 0 && tried < 40) {
                tried++
                val winStart = maxOf(0, at - 300)
                val window = js.substring(winStart, at)
                val header = Regex(
                    """(?:function\s+($N)\s*|($N)\s*=\s*function\s*)""" +
                    """\(\s*($N)\s*\)\s*\{\s*\3\s*=\s*\3$""")
                    .find(window)
                if (header != null) {
                    val name = header.groupValues[1]
                        .ifBlank { header.groupValues[2] }
                    val defStart = winStart + header.range.first
                    val brace = js.indexOf('{', defStart)
                    val end = if (brace >= 0)
                        scanBalanced(js, brace, '{', '}', 8_000)
                    else -1
                    if (end > 0) {
                        val fn = js.substring(defStart, end)
                        if (looksLikeDecipher(fn)) {
                            return buildDefs(js, fn, name) to name
                        }
                    }
                }
                at = js.indexOf(splitMark, at + 1)
            }
        }
        // G2 usage-site: names the player itself calls with the
        // signature. Each candidate definition must still look
        // like a decipher function (split + join) to be taken.
        val usagePatterns = listOf(
            Regex("""encodeURIComponent\(\s*($N)(?:\[(\d+)\])?\s*\("""),
            Regex("""($N)(?:\[(\d+)\])?\s*\(\s*decodeURIComponent\("""),
            Regex("""\.set\(\s*"signature"\s*,\s*($N)(?:\[(\d+)\])?\s*\("""),
            Regex("""($N)(?:\[(\d+)\])?\s*\(\s*$N\.get\(\s*"s"\s*\)\s*\)"""),
        )
        for (pattern in usagePatterns) {
            for (m in pattern.findAll(js).take(20)) {
                val name = m.groupValues[1]
                if (name in KEYWORDS) continue
                val idx = m.groupValues.getOrNull(2)
                    ?.toIntOrNull()
                val found = definitionFor(js, name, idx, "__sigfn")
                    ?: continue
                if (looksLikeDecipher(found.first)) {
                    return buildDefs(js, found.first, name) to
                        found.second
                }
            }
        }
        return null
    }

    private fun looksLikeDecipher(fn: String): Boolean =
        fn.length <= 8_000 &&
            (fn.contains(""".split("")""") ||
                fn.contains(".split('')")) &&
            (fn.contains(""".join("")""") ||
                fn.contains(".join('')"))

    /** (defs, call) for the n-transform function, or null. */
    private fun extractN(js: String): Pair<String, String>? {
        val usagePatterns = listOf(
            // Classic: .get("n"))&&(b=NAME[idx](b)
            Regex("""\.get\(\s*"n"\s*\)\s*\)\s*&&\s*\(\s*($N)\s*=""" +
                """\s*($N)(?:\[(\d+)\])?\s*\(\s*\1\s*\)"""),
            // .set("n", NAME(...))
            Regex("""\.set\(\s*"n"\s*,\s*($N)(?:\[(\d+)\])?\s*\("""),
            // Generic: .get("n") ... NAME( within the statement.
            Regex("""\.get\(\s*"n"\s*\)[^;]{0,80}?""" +
                """($N)(?:\[(\d+)\])?\s*\("""),
        )
        for ((pi, pattern) in usagePatterns.withIndex()) {
            for (m in pattern.findAll(js).take(20)) {
                // Pattern 0 captures (var, name, idx); the rest
                // capture (name, idx).
                val name = if (pi == 0) m.groupValues[2]
                    else m.groupValues[1]
                val idx = (if (pi == 0) m.groupValues.getOrNull(3)
                    else m.groupValues.getOrNull(2))?.toIntOrNull()
                if (name in KEYWORDS || name.length < 2) continue
                val found = definitionFor(js, name, idx, "__nfn")
                    ?: continue
                // The n function is a chunky transform, never a
                // one-liner getter; reject tiny/huge extractions.
                if (found.first.length !in 80..60_000) continue
                return buildDefs(js, found.first, name) to found.second
            }
        }
        return null
    }

    /** Definition text + callee expression for NAME or NAME[idx]
     *  (array-of-functions shape). Null when not found/bounded out. */
    private fun definitionFor(js: String, name: String, idx: Int?,
                              alias: String): Pair<String, String>? {
        if (idx != null) {
            val element = arrayElement(js, name, idx) ?: return null
            val el = element.trim()
            return when {
                el.startsWith("function") ->
                    "var $alias=$el;" to alias
                el.matches(Regex(N)) -> {
                    val def = findNamedFunction(js, el, 60_000)
                        ?: return null
                    def to el
                }
                else -> null
            }
        }
        val def = findNamedFunction(js, name, 60_000) ?: return null
        return def to name
    }

    /** fnText plus one level of dependencies: helper objects it
     *  calls methods on (OBJ.method(...)), plain functions it
     *  calls, and lookup arrays/objects it indexes (ID[...]).
     *  Bounded: each dep <= 30 KB, total defs <= 160 KB. Deps
     *  that cannot be found are simply absent -- evaluation
     *  then fails clean and the caller falls through. */
    private fun buildDefs(js: String, fnText: String,
                          selfName: String): String {
        val parts = mutableListOf<String>()
        var total = fnText.length
        fun add(dep: String?) {
            if (dep.isNullOrBlank()) return
            if (total + dep.length > 160_000) return
            if (parts.any { it == dep }) return
            parts += dep
            total += dep.length
        }
        // Helper objects: OBJ.method( calls inside the function.
        Regex("""($N)\.($N)\s*\(""").findAll(fnText)
            .map { it.groupValues[1] }.distinct()
            .filter { it !in KEYWORDS && it != selfName }
            .take(6)
            .forEach { add(findHelperObject(js, it)) }
        // Plain called functions.
        Regex("""(?<![A-Za-z0-9_$.])($N)\s*\(""").findAll(fnText)
            .map { it.groupValues[1] }.distinct()
            .filter { it !in KEYWORDS && it != selfName }
            .take(12)
            .forEach { add(findNamedFunction(js, it, 30_000)) }
        // Indexed lookup tables: ID[ ... ] where ID is not a
        // local string/array op target we already have.
        Regex("""(?<![A-Za-z0-9_$.])($N)\s*\[""").findAll(fnText)
            .map { it.groupValues[1] }.distinct()
            .filter { it !in KEYWORDS && it != selfName }
            .take(8)
            .forEach { add(findVarLiteral(js, it, 30_000)) }
        val fn = if (fnText.trimStart().startsWith("function") ||
            fnText.trimStart().startsWith("var ")) fnText
            else "var $fnText"
        return (parts + fn).joinToString("\n")
    }

    /** `function NAME(...) {...}` or `NAME=function(...) {...}`
     *  cut out by balanced-brace scan. Returned as a statement. */
    private fun findNamedFunction(js: String, name: String,
                                  maxLen: Int): String? {
        val esc = Regex.escape(name)
        val patterns = listOf(
            Regex("""function\s+$esc\s*\("""),
            Regex("""(?<![A-Za-z0-9_$.])$esc\s*=\s*function\s*\("""),
        )
        for ((pi, pattern) in patterns.withIndex()) {
            val m = pattern.find(js) ?: continue
            val brace = js.indexOf('{', m.range.last)
            if (brace < 0) continue
            val end = scanBalanced(js, brace, '{', '}', maxLen)
            if (end < 0) continue
            val text = js.substring(m.range.first, end)
            return if (pi == 0) text else "var $text;"
        }
        return null
    }

    /** Helper object definition: `var OBJ={...}`, `OBJ={...}`,
     *  `var OBJ=[...]`, or scattered `OBJ.method=function...`
     *  assignments gathered under a fresh object. */
    private fun findHelperObject(js: String, obj: String): String? {
        findVarLiteral(js, obj, 20_000)?.let { return it }
        val esc = Regex.escape(obj)
        val assigns = Regex(
            """(?<![A-Za-z0-9_$.])$esc\.($N)\s*=\s*function\s*\(""")
            .findAll(js).take(8).mapNotNull { m ->
                val brace = js.indexOf('{', m.range.last)
                if (brace < 0) null else {
                    val end = scanBalanced(js, brace, '{', '}', 4_000)
                    if (end < 0) null
                    else js.substring(m.range.first, end) + ";"
                }
            }.toList()
        if (assigns.isEmpty()) return null
        return "var $obj={};\n" + assigns.joinToString("\n")
    }

    /** `var NAME={...}` / `var NAME=[...]` (also bare NAME=)
     *  literal definition, size-bounded. */
    private fun findVarLiteral(js: String, name: String,
                               maxLen: Int): String? {
        val esc = Regex.escape(name)
        val m = Regex(
            """(?<![A-Za-z0-9_$.])(?:var\s+)?$esc\s*=\s*([\[{])""")
            .find(js) ?: return null
        val open = m.groupValues[1][0]
        val close = if (open == '[') ']' else '}'
        val openIdx = m.range.last
        val end = scanBalanced(js, openIdx, open, close, maxLen)
        if (end < 0) return null
        return "var $name=" + js.substring(openIdx, end) + ";"
    }

    /** Element [idx] of `NAME=[...]` / `var NAME=[...]`, split
     *  on top-level commas with string/comment awareness. */
    private fun arrayElement(js: String, name: String,
                             idx: Int): String? {
        val esc = Regex.escape(name)
        val m = Regex(
            """(?<![A-Za-z0-9_$.])(?:var\s+)?$esc\s*=\s*\[""")
            .find(js) ?: return null
        val openIdx = m.range.last
        val end = scanBalanced(js, openIdx, '[', ']', 500_000)
        if (end < 0) return null
        val inner = js.substring(openIdx + 1, end - 1)
        val elements = splitTopLevel(inner)
        return elements.getOrNull(idx)
    }

    private fun splitTopLevel(s: String): List<String> {
        val out = mutableListOf<String>()
        var depth = 0
        var start = 0
        var i = 0
        var quote: Char? = null
        while (i < s.length) {
            val c = s[i]
            if (quote != null) {
                if (c == '\\') i++
                else if (c == quote) quote = null
            } else when (c) {
                '"', '\'', '`' -> quote = c
                '{', '[', '(' -> depth++
                '}', ']', ')' -> depth--
                ',' -> if (depth == 0) {
                    out += s.substring(start, i)
                    start = i + 1
                }
            }
            i++
        }
        if (start < s.length) out += s.substring(start)
        return out
    }

    /** Index just past the matching close bracket, or -1.
     *  String/comment/template/regex-literal aware (regex via
     *  the usual previous-significant-char heuristic). Bounded
     *  by [maxLen] so a bad extraction cannot scan forever. */
    private fun scanBalanced(js: String, openIdx: Int, open: Char,
                             close: Char, maxLen: Int): Int {
        var depth = 0
        var i = openIdx
        val limit = minOf(js.length, openIdx + maxLen)
        var quote: Char? = null
        var prevSignificant = ' '
        while (i < limit) {
            val c = js[i]
            if (quote != null) {
                if (c == '\\') { i += 2; continue }
                if (c == quote) { quote = null; prevSignificant = c }
                i++
                continue
            }
            when {
                c == '"' || c == '\'' || c == '`' -> quote = c
                c == '/' && i + 1 < limit && js[i + 1] == '/' -> {
                    val nl = js.indexOf('\n', i)
                    i = if (nl < 0) limit else nl
                    continue
                }
                c == '/' && i + 1 < limit && js[i + 1] == '*' -> {
                    val endComment = js.indexOf("*/", i + 2)
                    if (endComment < 0) return -1
                    i = endComment + 2
                    continue
                }
                c == '/' && (prevSignificant in "(,=:[!&|?;{}" ||
                    prevWordIsRegexKeyword(js, i)) -> {
                    // Regex literal: skip to its closing slash,
                    // honoring character classes.
                    i++
                    var inClass = false
                    while (i < limit) {
                        val r = js[i]
                        if (r == '\\') { i += 2; continue }
                        if (r == '[') inClass = true
                        else if (r == ']') inClass = false
                        else if (r == '/' && !inClass) break
                        else if (r == '\n') break
                        i++
                    }
                    prevSignificant = '/'
                }
                c == open -> { depth++; prevSignificant = c }
                c == close -> {
                    depth--
                    if (depth == 0) return i + 1
                    prevSignificant = c
                }
                !c.isWhitespace() -> prevSignificant = c
            }
            i++
        }
        return -1
    }

    /** True when the token before a '/' is a keyword that can
     *  precede a regex literal (return /re/, case /re/: ...),
     *  so the balanced scanner does not mistake it for division. */
    private fun prevWordIsRegexKeyword(js: String, slashIdx: Int): Boolean {
        var end = slashIdx
        while (end > 0 && js[end - 1] == ' ') end--
        var start = end
        while (start > 0 && js[start - 1].isLetter()) start--
        if (start == end) return false
        return js.substring(start, end) in setOf(
            "return", "typeof", "case", "in", "of", "new",
            "delete", "void", "do", "else", "yield", "await")
    }

    // ---------------------------------------------------------------
    // G3: string-table normalization
    // ---------------------------------------------------------------

    /** Substitute TABLE[idx] and accessor(idx) lookups with the
     *  quoted string literals they stand for, so G1/G2 patterns
     *  can see "split"/"join"/"n" again. Null when no sizable
     *  string table exists. A ROTATED table (shuffle IIFE) is
     *  not un-rotated here: substitution then yields wrong
     *  literals, extraction still misses, and the caller falls
     *  through clean -- named gap, never a faked solve. */
    internal fun normalizeStringTable(js: String): String? {
        val table = largestStringTable(js) ?: return null
        val (name, entries) = table
        var out = js
        val esc = Regex.escape(name)
        out = Regex("""(?<![A-Za-z0-9_$.])$esc\[(\d+)\]""")
            .replace(out) { m ->
                val idx = m.groupValues[1].toIntOrNull()
                val entry = idx?.let { entries.getOrNull(it) }
                if (entry != null) JSONObject.quote(entry)
                else m.value
            }
        // Accessor shape: function ACC(a){return TABLE[a-N]}
        // (or var ACC=function(a){...}); calls ACC(123) then
        // stand for entries[123-N].
        val accessor = Regex(
            """(?:function\s+($N)\s*|($N)\s*=\s*function\s*)""" +
            """\(\s*($N)\s*\)\s*\{\s*return\s+$esc\[\s*\3\s*""" +
            """(?:([+\-])\s*(\d+))?\s*\]\s*;?\s*\}""").find(js)
        if (accessor != null) {
            val accName = accessor.groupValues[1]
                .ifBlank { accessor.groupValues[2] }
            val offset = (accessor.groupValues.getOrNull(5)
                ?.toIntOrNull() ?: 0) *
                if (accessor.groupValues.getOrNull(4) == "-") -1
                else 1
            if (accName.isNotBlank() && accName != name) {
                out = Regex(
                    """(?<![A-Za-z0-9_$.])${Regex.escape(accName)}""" +
                    """\((\d+)\)""").replace(out) { m ->
                    val idx = m.groupValues[1].toIntOrNull()
                        ?.plus(offset)
                    val entry = idx?.let { entries.getOrNull(it) }
                    if (entry != null) JSONObject.quote(entry)
                    else m.value
                }
            }
        }
        // Bracket-string member access (a["split"]("")) is
        // the usual string-table shape; rewrite it to dot form
        // (a.split("")) so the G1/G2 patterns can see it. The
        // normalized text is only ever used for extraction.
        out = Regex("""\["([A-Za-z_$][A-Za-z0-9_$]*)"\]""")
            .replace(out) { "." + it.groupValues[1] }
        out = Regex("""\['([A-Za-z_$][A-Za-z0-9_$]*)'\]""")
            .replace(out) { "." + it.groupValues[1] }
        return if (out == js) null else out
    }

    /** Largest `NAME=["...","...",...]` string array (>= 20
     *  entries) in the player, parsed manually (linear scan,
     *  no backtracking regex over megabytes). */
    private fun largestStringTable(
        js: String): Pair<String, List<String>>? {
        var best: Pair<String, List<String>>? = null
        for (mark in listOf("=[\"", "=['", "= [\"", "= ['")) {
            var at = js.indexOf(mark)
            var tried = 0
            while (at >= 0 && tried < 60) {
                tried++
                // Variable name immediately before '='.
                var nameEnd = at
                while (nameEnd > 0 && js[nameEnd - 1] == ' ')
                    nameEnd--
                var nameStart = nameEnd
                while (nameStart > 0 &&
                    (js[nameStart - 1].isLetterOrDigit() ||
                        js[nameStart - 1] == '_' ||
                        js[nameStart - 1] == '$')) nameStart--
                val name = js.substring(nameStart, nameEnd)
                if (name.isNotEmpty() &&
                    (name[0].isLetter() || name[0] == '_' ||
                        name[0] == '$')) {
                    val entries = parseStringArray(js, at + 1)
                    if (entries != null && entries.size >= 20 &&
                        entries.size > (best?.second?.size ?: 0)) {
                        best = name to entries
                    }
                }
                at = js.indexOf(mark, at + 1)
            }
        }
        return best
    }

    /** Parse `["a","b",...]` at [openIdx] (the '['). Every
     *  element must be a string literal; anything else aborts. */
    private fun parseStringArray(js: String,
                                 openIdx: Int): List<String>? {
        val out = mutableListOf<String>()
        var i = openIdx + 1
        while (i < js.length && out.size <= 20_000) {
            while (i < js.length && js[i].isWhitespace()) i++
            if (i >= js.length) return null
            if (js[i] == ']') return out
            val quote = js[i]
            if (quote != '"' && quote != '\'') return null
            i++
            val sb = StringBuilder()
            var closed = false
            while (i < js.length) {
                val c = js[i]
                if (c == '\\' && i + 1 < js.length) {
                    val e = js[i + 1]
                    when (e) {
                        'n' -> { sb.append('\n'); i += 2 }
                        'r' -> { sb.append('\r'); i += 2 }
                        't' -> { sb.append('\t'); i += 2 }
                        'b' -> { sb.append('\b'); i += 2 }
                        'f' -> { sb.append('\u000C'); i += 2 }
                        'x' -> {
                            val hex = js.substring(
                                i + 2, minOf(i + 4, js.length))
                            val v = hex.toIntOrNull(16)
                            if (v == null || hex.length < 2)
                                return null
                            sb.append(v.toChar()); i += 4
                        }
                        'u' -> {
                            val hex = js.substring(
                                i + 2, minOf(i + 6, js.length))
                            val v = hex.toIntOrNull(16)
                            if (v == null || hex.length < 4)
                                return null
                            sb.append(v.toChar()); i += 6
                        }
                        else -> { sb.append(e); i += 2 }
                    }
                } else if (c == quote) {
                    closed = true
                    i++
                    break
                } else {
                    sb.append(c)
                    i++
                }
            }
            if (!closed) return null
            out += sb.toString()
            while (i < js.length && js[i].isWhitespace()) i++
            if (i < js.length && js[i] == ',') { i++; continue }
            if (i < js.length && js[i] == ']') return out
            return null
        }
        return null
    }

    // ---------------------------------------------------------------
    // Hidden WebView evaluation (main thread, latch-bounded)
    // ---------------------------------------------------------------

    private val evalLock = ReentrantLock()
    // Lazy: object init must not touch the main looper (the
    // extraction half is pure text work, proof-tested off-device).
    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }
    @Volatile private var webView: WebView? = null
    @Volatile private var webReady: Boolean = false

    /** Evaluate defs + call(input) in the hidden WebView.
     *  Null on timeout/error/non-string result. The caller
     *  thread always returns by the deadline; a WebView that
     *  timed out is destroyed so a wedged JS engine cannot
     *  poison later solves. */
    private fun eval(ctx: Context, defs: String, call: String,
                     input: String, deadline: Long): String? {
        if (Looper.myLooper() == Looper.getMainLooper()) return null
        val locked = try {
            evalLock.tryLock(
                maxOf(0L, minOf(remainMs(deadline) - 300, 5_000L)),
                TimeUnit.MILLISECONDS)
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt(); false
        }
        if (!locked) return null
        try {
            if (!ensureWebView(ctx, deadline)) return null
            val script = "(function(){try{\n" + defs +
                "\nreturn String(" + call + "(" +
                JSONObject.quote(input) +
                "));}catch(e){return null;}})()"
            val latch = CountDownLatch(1)
            val raw = AtomicReference<String?>(null)
            val posted = mainHandler.post {
                val wv = webView
                if (wv == null) {
                    latch.countDown()
                } else {
                    runCatching {
                        wv.evaluateJavascript(script) { value ->
                            raw.set(value)
                            latch.countDown()
                        }
                    }.onFailure { latch.countDown() }
                }
            }
            if (!posted) return null
            val waitMs = minOf(3_000L, remainMs(deadline))
            if (waitMs <= 0 ||
                !latch.await(waitMs, TimeUnit.MILLISECONDS)) {
                poisonWebView()
                Api.logProof("cipher eval timeout call=$call")
                return null
            }
            val value = raw.get() ?: return null
            if (value == "null" || value.isBlank()) return null
            // evaluateJavascript returns the JSON encoding of
            // the JS result: a quoted string for our String(...).
            val parsed = runCatching {
                JSONTokener(value).nextValue()
            }.getOrNull()
            return (parsed as? String)?.takeIf { it.isNotBlank() }
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
            return null
        } finally {
            evalLock.unlock()
        }
    }

    private fun ensureWebView(ctx: Context, deadline: Long): Boolean {
        if (webView != null && webReady) return true
        val latch = CountDownLatch(1)
        val appCtx = ctx.applicationContext
        val posted = mainHandler.post {
            runCatching {
                if (webView == null) {
                    val wv = WebView(appCtx)
                    wv.settings.javaScriptEnabled = true
                    // The solver page never loads anything real:
                    // no network, no storage, no file access.
                    wv.settings.blockNetworkLoads = true
                    wv.settings.domStorageEnabled = false
                    wv.settings.allowFileAccess = false
                    wv.settings.allowContentAccess = false
                    wv.webViewClient = object : WebViewClient() {
                        override fun onPageFinished(
                            view: WebView?, url: String?) {
                            webReady = true
                            latch.countDown()
                        }
                    }
                    webView = wv
                    webReady = false
                    wv.loadDataWithBaseURL(
                        "about:blank", "<html><body></body></html>",
                        "text/html", "utf-8", null)
                } else if (webReady) {
                    latch.countDown()
                }
                // else: first load still in flight; its
                // onPageFinished counts this latch down only if
                // it is the creating call -- a concurrent waiter
                // times out bounded and retries next solve.
            }.onFailure { latch.countDown() }
        }
        if (!posted) return false
        val waitMs = minOf(3_000L, remainMs(deadline))
        if (waitMs <= 0) return false
        val done = try {
            latch.await(waitMs, TimeUnit.MILLISECONDS)
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt(); false
        }
        return done && webView != null && webReady
    }

    private fun poisonWebView() {
        val wv = webView
        webView = null
        webReady = false
        if (wv != null) {
            mainHandler.post {
                runCatching {
                    wv.stopLoading()
                    wv.destroy()
                }
            }
        }
    }
}
