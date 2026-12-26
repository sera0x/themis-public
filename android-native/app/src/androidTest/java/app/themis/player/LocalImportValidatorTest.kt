package app.themis.player

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Pure-validator proof for local import (bundle183): extension,
 * MIME, size, duration and magic tables. No src/test source set
 * exists in this module, so this runs with the androidTest
 * suite; the functions under test touch no Android APIs.
 */
class LocalImportValidatorTest {

    @Test
    fun pickerMimeArrayIsExactAudioOnly() {
        assertEquals(
            listOf("audio/mpeg", "audio/mp4", "audio/x-m4a",
                "audio/aac", "audio/ogg", "audio/opus",
                "audio/flac", "audio/x-flac", "audio/wav",
                "audio/x-wav"),
            LocalAudioValidator.PICKER_MIME_TYPES.toList())
        assertFalse(LocalAudioValidator.PICKER_MIME_TYPES
            .any { it.contains('*') })
    }

    @Test
    fun extensionAllowlistAndDoubleExtension() {
        for (ext in listOf("mp3", "m4a", "aac", "ogg", "opus",
            "flac", "wav")) {
            assertEquals(ext,
                LocalAudioValidator.extensionOf("song.$ext"))
            assertEquals(ext,
                LocalAudioValidator.extensionOf("Song.${ext.uppercase()}"))
        }
        // Final extension rules: a renamed app/video rejects.
        assertNull(LocalAudioValidator.extensionOf("x.mp3.apk"))
        assertNull(LocalAudioValidator.extensionOf("x.mp4"))
        assertNull(LocalAudioValidator.extensionOf("x.mov"))
        assertNull(LocalAudioValidator.extensionOf("x.pdf"))
        assertNull(LocalAudioValidator.extensionOf("noext"))
        assertNull(LocalAudioValidator.extensionOf(".mp3"))
        assertNull(LocalAudioValidator.extensionOf("song."))
        assertNull(LocalAudioValidator.extensionOf("a/b.mp3"))
        assertNull(LocalAudioValidator.extensionOf(null))
        // Passes this layer only; magic + extractor still judge it.
        assertEquals("mp3",
            LocalAudioValidator.extensionOf("x.apk.mp3"))
    }

    @Test
    fun mimeMustMatchExtensionExactly() {
        assertTrue(LocalAudioValidator
            .mimeMatches("mp3", "audio/mpeg"))
        assertTrue(LocalAudioValidator
            .mimeMatches("m4a", "audio/mp4"))
        assertTrue(LocalAudioValidator
            .mimeMatches("m4a", "audio/x-m4a"))
        assertTrue(LocalAudioValidator
            .mimeMatches("opus", "audio/opus"))
        assertTrue(LocalAudioValidator
            .mimeMatches("opus", "audio/ogg"))
        assertTrue(LocalAudioValidator
            .mimeMatches("flac", "audio/x-flac"))
        assertTrue(LocalAudioValidator
            .mimeMatches("wav", "audio/x-wav"))
        // Everything else rejects, including plausible lies.
        assertFalse(LocalAudioValidator.mimeMatches("mp3", null))
        assertFalse(LocalAudioValidator
            .mimeMatches("mp3", "application/octet-stream"))
        assertFalse(LocalAudioValidator
            .mimeMatches("mp3", "video/mp4"))
        assertFalse(LocalAudioValidator
            .mimeMatches("mp3", "audio/mp4"))
        assertFalse(LocalAudioValidator
            .mimeMatches("m4a", "audio/mpeg"))
        assertFalse(LocalAudioValidator
            .mimeMatches("ogg", "audio/opus"))
        assertFalse(LocalAudioValidator
            .mimeMatches("wav", "audio/vnd.wave"))
        assertNotNull(LocalAudioValidator
            .nameMimeRejection("song.mp3", "video/mp4"))
        assertNull(LocalAudioValidator
            .nameMimeRejection("song.mp3", "audio/mpeg"))
    }

    @Test
    fun sizeAndDurationBounds() {
        val free = 2L * 1024 * 1024 * 1024
        assertNotNull(LocalAudioValidator.sizeRejection(0, free))
        assertNotNull(LocalAudioValidator
            .sizeRejection(LocalAudioValidator.MIN_BYTES - 1, free))
        assertNull(LocalAudioValidator
            .sizeRejection(LocalAudioValidator.MIN_BYTES, free))
        assertNull(LocalAudioValidator
            .sizeRejection(LocalAudioValidator.MAX_BYTES, free))
        assertNotNull(LocalAudioValidator
            .sizeRejection(LocalAudioValidator.MAX_BYTES + 1, free))
        assertNotNull(LocalAudioValidator.sizeRejection(
            50L * 1024 * 1024, 40L * 1024 * 1024))
        // Unknown reported size is judged on copied bytes.
        assertNull(LocalAudioValidator.sizeRejection(null, free))
        assertNotNull(LocalAudioValidator.copiedSizeRejection(0))
        assertNull(LocalAudioValidator.copiedSizeRejection(
            LocalAudioValidator.MIN_BYTES))
        assertNotNull(LocalAudioValidator.copiedSizeRejection(
            LocalAudioValidator.MAX_BYTES + 1))
        assertNotNull(LocalAudioValidator.durationRejection(null))
        assertNotNull(LocalAudioValidator.durationRejection(999))
        assertNull(LocalAudioValidator.durationRejection(1_000))
        assertNull(LocalAudioValidator.durationRejection(
            LocalAudioValidator.MAX_DURATION_MS))
        assertNotNull(LocalAudioValidator.durationRejection(
            LocalAudioValidator.MAX_DURATION_MS + 1))
    }

    private fun head(vararg bytes: Int): ByteArray =
        ByteArray(64).also { out ->
            bytes.forEachIndexed { i, b -> out[i] = b.toByte() }
        }

    private fun headAscii(at: Int, text: String,
                          size: Int = 64): ByteArray =
        ByteArray(size).also { out ->
            text.toByteArray(Charsets.US_ASCII)
                .copyInto(out, at)
        }

    @Test
    fun magicBytesPerExtension() {
        // mp3: ID3 tag or a sane MPEG frame sync.
        assertTrue(LocalAudioValidator.magicMatches(
            "mp3", headAscii(0, "ID3")))
        assertTrue(LocalAudioValidator.magicMatches(
            "mp3", head(0xFF, 0xFB, 0x90, 0x00)))
        assertFalse(LocalAudioValidator.magicMatches(
            "mp3", head(0xFF, 0xE0, 0x00, 0x00)))
        // m4a: ftyp with M4A/M4B brand only, never isom/mp42.
        val m4a = headAscii(4, "ftyp").also {
            "M4A ".toByteArray(Charsets.US_ASCII).copyInto(it, 8)
        }
        assertTrue(LocalAudioValidator.magicMatches("m4a", m4a))
        val mp4 = headAscii(4, "ftyp").also {
            "isom".toByteArray(Charsets.US_ASCII).copyInto(it, 8)
        }
        assertFalse(LocalAudioValidator.magicMatches("m4a", mp4))
        // aac: ADTS sync.
        assertTrue(LocalAudioValidator.magicMatches(
            "aac", head(0xFF, 0xF1, 0x50, 0x80)))
        assertFalse(LocalAudioValidator.magicMatches(
            "aac", head(0xFF, 0xFB, 0x90, 0x00)))
        // ogg vorbis vs opus are not interchangeable.
        val vorbis = headAscii(0, "OggS").also {
            "\u0001vorbis".toByteArray(Charsets.US_ASCII)
                .copyInto(it, 28)
        }
        assertTrue(LocalAudioValidator.magicMatches("ogg", vorbis))
        assertFalse(LocalAudioValidator.magicMatches("opus", vorbis))
        val opus = headAscii(0, "OggS").also {
            "OpusHead".toByteArray(Charsets.US_ASCII)
                .copyInto(it, 28)
        }
        assertTrue(LocalAudioValidator.magicMatches("opus", opus))
        assertFalse(LocalAudioValidator.magicMatches("ogg", opus))
        // flac / wav.
        assertTrue(LocalAudioValidator.magicMatches(
            "flac", headAscii(0, "fLaC")))
        val wav = headAscii(0, "RIFF").also {
            "WAVE".toByteArray(Charsets.US_ASCII).copyInto(it, 8)
        }
        assertTrue(LocalAudioValidator.magicMatches("wav", wav))
        val avi = headAscii(0, "RIFF").also {
            "AVI ".toByteArray(Charsets.US_ASCII).copyInto(it, 8)
        }
        assertFalse(LocalAudioValidator.magicMatches("wav", avi))
        // Cross-format lies reject.
        assertFalse(LocalAudioValidator.magicMatches("mp3", m4a))
        assertFalse(LocalAudioValidator.magicMatches(
            "flac", headAscii(0, "ID3")))
    }

    @Test
    fun extractorMimeAndLocalId() {
        assertTrue(LocalAudioValidator
            .extractorMimeMatches("mp3", "audio/mpeg"))
        assertTrue(LocalAudioValidator
            .extractorMimeMatches("m4a", "audio/mp4a-latm"))
        assertTrue(LocalAudioValidator
            .extractorMimeMatches("ogg", "audio/vorbis"))
        assertTrue(LocalAudioValidator
            .extractorMimeMatches("opus", "audio/opus"))
        assertTrue(LocalAudioValidator
            .extractorMimeMatches("wav", "audio/raw"))
        assertFalse(LocalAudioValidator
            .extractorMimeMatches("mp3", "audio/mp4a-latm"))
        assertFalse(LocalAudioValidator
            .extractorMimeMatches("ogg", "audio/opus"))
        assertFalse(LocalAudioValidator
            .extractorMimeMatches("mp3", "video/avc"))
        assertFalse(LocalAudioValidator
            .extractorMimeMatches("mp3", null))

        val sha = "a".repeat(64)
        assertTrue(LocalAudioValidator.isLocalId("local:$sha"))
        assertFalse(LocalAudioValidator.isLocalId("local:xyz"))
        assertFalse(LocalAudioValidator.isLocalId(sha))
        assertFalse(LocalAudioValidator.isLocalId(null))
    }
}
