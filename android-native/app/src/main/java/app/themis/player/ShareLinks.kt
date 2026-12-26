package app.themis.player

import android.net.Uri

/** Canonical share links: https://playthemis.xyz/s/<kind>?…
 *  (bundle 184: public domain on share links, API BASE stays
 *  dkit; parser accepts both hosts)
 *  The server landing shows the song/artist/playlist/album with
 *  Open in THEMIS (themis://<kind>?…), Play on web and Get the app.
 *  This app parses both forms, so the same link works installed or not.
 *
 *  App-link verification (autoVerify) needs a stable release signing
 *  key; CI debug builds use per-runner debug keys, so the manifest
 *  keeps autoVerify off (Android shows the app chooser for https)
 *  until a release keystore exists. assetlinks.json is already served
 *  with the distributed APK fingerprint -- flip autoVerify then. */
object ShareLinks {
    const val SHARE_BASE = "https://playthemis.xyz"
    private fun link(kind: String, params: Map<String, String>): String {
        val b = Uri.parse("$SHARE_BASE/s/$kind").buildUpon()
        params.forEach { (k, v) -> if (v.isNotBlank()) b.appendQueryParameter(k, v) }
        return b.build().toString()
    }

    fun track(t: Track): String {
        // Short canonical form: /s/track/<videoId> -- the id alone names
        // the song, the landing fills title/artist/artwork server-side.
        // Old long ?title=&artist=&v= links still open (server + parser
        // keep accepting them); only fall back to that form when the
        // track has no usable video id.
        val vid = (t.videoId ?: "").trim()
            .removePrefix("ytm:").removePrefix("yt:")
        if (vid.length >= 6 && vid.all { it.isLetterOrDigit() || it == '-' || it == '_' }) {
            return "$SHARE_BASE/s/track/$vid"
        }
        return link("track", mapOf("title" to t.title, "artist" to t.displayArtist))
    }

    fun artist(name: String): String =
        link("artist", mapOf("name" to primaryArtistName(name).ifBlank { name }))

    fun playlist(id: String, name: String): String =
        link("playlist", mapOf("id" to id, "name" to name))

    fun album(name: String, artist: String): String =
        link("album", mapOf("name" to name, "artist" to artist))

    data class DeepLink(
        val kind: String,
        val title: String = "",
        val artist: String = "",
        val videoId: String = "",
        val name: String = "",
        val id: String = "",
    )

    /** Parse themis://<kind>?… or https://playthemis.xyz/s/<kind>?… (dkit too)
     *  Path form carries the id: /s/track/<videoId>, themis://track/<videoId>. */
    fun parse(uri: Uri?): DeepLink? {
        uri ?: return null
        var pathId = ""
        val kind = when {
            uri.scheme == "themis" -> {
                pathId = uri.path?.removePrefix("/") ?: ""
                uri.host
            }
            uri.scheme == "https" && (uri.host == "playthemis.xyz" ||
                uri.host == "themis.dkit.name.ng") &&
                uri.path?.startsWith("/s/") == true -> {
                val rest = uri.path!!.removePrefix("/s/")
                pathId = rest.substringAfter("/", "")
                rest.substringBefore("/")
            }
            // Circle /c/<code> + Blend invite /b/<code> landings.
            uri.scheme == "https" && (uri.host == "playthemis.xyz" ||
                uri.host == "themis.dkit.name.ng") &&
                (uri.path?.startsWith("/c/") == true ||
                    uri.path?.startsWith("/b/") == true) -> {
                pathId = uri.path!!.substring(3)
                if (uri.path!!.startsWith("/c/")) "circle" else "blend"
            }
            else -> null
        } ?: return null
        if (kind !in setOf("track", "artist", "playlist", "album",
                "taste", "collab", "circle", "blend")) return null
        fun q(k: String) = uri.getQueryParameter(k)?.trim().orEmpty()
        return DeepLink(
            kind = kind,
            title = q("title"),
            artist = q("artist"),
            videoId = q("v").ifBlank { pathId }
                .filter { it.isLetterOrDigit() || it == '-' || it == '_' },
            name = q("name"),
            id = q("id").ifBlank { q("code") }.ifBlank { pathId },
        )
    }
}
