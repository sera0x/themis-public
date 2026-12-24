package app.themis.player

import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * 0.5.19 cipher+n proof (Excel 2026-12-24): deterministic
 * asserts only -- extraction generations on SYNTHETIC players
 * (classic split/join + helper object, and a string-table
 * player the classic regexes cannot see), signatureCipher
 * parsing, player-path extraction, the alternate-copy strict
 * gate, and the diag line shape. No network verdict: whether
 * extraction works on the CURRENT real player (e03ac44d,
 * string-table obfuscated) is a phone test via the diag
 * cipher seen/solved/failed + n-solved + altcopy counters.
 */
@RunWith(AndroidJUnit4::class)
class Resolver019ProofTest {

    private val classicPlayer = """
        var Xx={rv:function(a){a.reverse()},
          sp:function(a,b){a.splice(0,b)},
          sw:function(a,b){var c=a[0];a[0]=a[b%a.length];
            a[b%a.length]=c}};
        var Ab=function(a){a=a.split("");Xx.rv(a);Xx.sp(a,2);
          Xx.sw(a,5);return a.join("")};
        var Nn=[function(a){var b=a.split("").reverse().join("");
          return b+"-transformed-n-value-padding-0123456789"}];
        function useSig(c,d){d.set("signature",
          encodeURIComponent(Ab(c)))}
        function useN(e,b){e.get("n"))&&(b=Nn[0](b));return b}
    """.trimIndent()

    private val stringTablePlayer = """
        var T=["split","","join","n","signature","get",
          "f6","f7","f8","f9","f10","f11","f12","f13","f14",
          "f15","f16","f17","f18","f19","f20","f21","f22","f23"];
        var Ab=function(a){a=a[T[0]](T[1]);a.reverse();
          return a[T[2]](T[1])};
        var Nn=[function(a){var b=a[T[0]](T[1]).reverse()[T[2]](T[1]);
          return b+"-transformed-n-value-padding-0123456789"}];
        function useN(e,b){e[T[5]](T[3]))&&(b=Nn[0](b));return b}
    """.trimIndent()

    @Test
    fun classicExtraction() {
        val deadline = System.currentTimeMillis() + 10_000
        val ex = CipherSolver.extract(classicPlayer, "testclassic",
            deadline)
        println("PROOF_019 classic decipher=${ex.decipherCall} " +
            "n=${ex.nCall}")
        assertEquals("Ab", ex.decipherCall)
        assertNotNull(ex.decipherDefs)
        assertTrue(ex.decipherDefs!!.contains("Xx"))
        assertTrue(ex.decipherDefs!!.contains(""".split("")"""))
        assertEquals("__nfn", ex.nCall)
        assertNotNull(ex.nDefs)
        assertTrue(ex.nDefs!!.contains("reverse"))
        println("PROOF_019_CLASSIC ok")
    }

    @Test
    fun stringTableExtraction() {
        // The classic shapes are invisible in the raw text...
        assertFalse(stringTablePlayer.contains(""".split("")"""))
        assertFalse(stringTablePlayer.contains("""get("n")"""))
        // ...but normalization + retry must find both halves.
        val deadline = System.currentTimeMillis() + 10_000
        val ex = CipherSolver.extract(stringTablePlayer,
            "testtable", deadline)
        println("PROOF_019 table decipher=${ex.decipherCall} " +
            "n=${ex.nCall}")
        assertEquals("Ab", ex.decipherCall)
        assertEquals("__nfn", ex.nCall)
        println("PROOF_019_TABLE ok")
    }

    @Test
    fun signatureCipherAndPlayerPath() {
        val parsed = CipherSolver.parseSignatureCipher(
            "s=abc%3Ddef&sp=sig&url=https%3A%2F%2Fexample.com" +
                "%2Fvideoplayback%3Fn%3Dxyz")
        assertNotNull(parsed)
        assertEquals("abc=def", parsed!!.first)
        assertEquals("sig", parsed.second)
        assertTrue(parsed.third.startsWith("https://example.com/"))
        assertNull(CipherSolver.parseSignatureCipher("sp=sig"))
        // sp defaults to "signature".
        val defaulted = CipherSolver.parseSignatureCipher(
            "s=abc&url=https://example.com/v")
        assertEquals("signature", defaulted!!.second)
        assertEquals(
            "/s/player/e03ac44d/player_ias_tcl/en_US/base.js",
            CipherSolver.extractPlayerPath(
                """<script src="/s/player/e03ac44d/""" +
                """player_ias_tcl/en_US/base.js"></script>"""))
        assertEquals(
            "/s/player/abc123/player_ias_tcl/en_US/base.js",
            CipherSolver.extractPlayerPath(
                """{"jsUrl":"\/s\/player\/abc123\/""" +
                """player_ias_tcl\/en_US\/base.js"}"""))
        assertNull(CipherSolver.extractPlayerPath("<html></html>"))
        println("PROOF_019_PARSE ok")
    }

    @Test
    fun altCopyGate() {
        fun cand(id: String, title: String, artist: String,
                 durMs: Long?) = Track(
            id = id, videoId = id, title = title,
            artist = artist, durationMs = durMs)
        // Same track, another upload: accept.
        assertTrue(OnDeviceResolver.altCopyAccept(
            "Song Title (Official Video)", "Artist - Topic", 200,
            cand("copy1", "Artist - Song Title", "Artist",
                201_000), "orig1"))
        // Same id, wrong duration, unknown duration: reject.
        assertFalse(OnDeviceResolver.altCopyAccept(
            "Song Title", "Artist", 200,
            cand("orig1", "Song Title", "Artist", 200_000),
            "orig1"))
        assertFalse(OnDeviceResolver.altCopyAccept(
            "Song Title", "Artist", 200,
            cand("copy2", "Song Title", "Artist", 215_000),
            "orig1"))
        assertFalse(OnDeviceResolver.altCopyAccept(
            "Song Title", "Artist", 200,
            cand("copy3", "Song Title", "Artist", null), "orig1"))
        // Derivative kinds the original is not: reject.
        for (bad in listOf("Song Title (Live)", "Song Title Remix",
            "Song Title (Sped Up)", "Song Title - Slowed",
            "Song Title (Cover)")) {
            assertFalse(bad, OnDeviceResolver.altCopyAccept(
                "Song Title", "Artist", 200,
                cand("copy4", bad, "Artist", 200_500), "orig1"))
        }
        // A live original may match a live copy.
        assertTrue(OnDeviceResolver.altCopyAccept(
            "Song Title (Live)", "Artist", 200,
            cand("copy5", "Song Title (Live)", "Artist",
                200_500), "orig1"))
        // Different song / different artist: reject. "Alive"
        // must not trip the live marker.
        assertFalse(OnDeviceResolver.altCopyAccept(
            "Song Title", "Artist", 200,
            cand("copy6", "Other Song", "Artist", 200_000),
            "orig1"))
        assertFalse(OnDeviceResolver.altCopyAccept(
            "Song Title", "Artist", 200,
            cand("copy7", "Song Title", "Someone Else", 200_000),
            "orig1"))
        assertTrue(OnDeviceResolver.altCopyAccept(
            "Alive", "Artist", 200,
            cand("copy8", "Alive", "Artist", 199_500), "orig1"))
        println("PROOF_019_ALTCOPY ok")
    }

    @Test
    fun diagLineShape() {
        val line = PlaybackDiag.line()
        println("PROOF_019 diag=$line")
        assertTrue(line.contains("cipher seen/solved/failed"))
        assertTrue(line.contains("n-solved"))
        assertTrue(line.contains("altcopy"))
        println("PROOF_019_RESOLVER_DONE")
    }
}
