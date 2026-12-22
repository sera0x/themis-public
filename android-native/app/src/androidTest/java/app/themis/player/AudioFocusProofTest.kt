package app.themis.player

import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.exoplayer.ExoPlayer
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Audio-focus interruption proof (CI emulator API 35): another
 * client taking permanent AUDIOFOCUS_GAIN (WhatsApp call / other
 * player shape) pauses THEMIS, and AudioFocusResume brings it
 * back once that client abandons focus -- no manual tap. A user
 * pause must never auto-resume.
 *
 * Honest limit: the "other app" is a second focus request from
 * this process, not real WhatsApp on HyperOS; only Excel's
 * Xiaomi proves that exact path.
 */
class AudioFocusProofTest {

    private fun silentWav(file: File, seconds: Int = 60) {
        val rate = 8000
        val dataBytes = rate * seconds * 2
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        header.put("RIFF".toByteArray()); header.putInt(36 + dataBytes)
        header.put("WAVE".toByteArray()); header.put("fmt ".toByteArray())
        header.putInt(16); header.putShort(1); header.putShort(1)
        header.putInt(rate); header.putInt(rate * 2)
        header.putShort(2); header.putShort(16)
        header.put("data".toByteArray()); header.putInt(dataBytes)
        FileOutputStream(file).use { out ->
            out.write(header.array())
            out.write(ByteArray(dataBytes))
        }
    }

    private fun await(desc: String, timeoutMs: Long, cond: () -> Boolean) {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            if (cond()) return
            Thread.sleep(250)
        }
        assertTrue("timed out: $desc", cond())
    }

    // ExoPlayer must be touched on its application (main) thread;
    // instrumentation thread reads throw wrong-thread.
    private fun mainBool(
        instrumentation: android.app.Instrumentation,
        block: () -> Boolean,
    ): Boolean {
        var result = false
        instrumentation.runOnMainSync { result = block() }
        return result
    }

    @Test
    fun permanentFocusLossAutoResumes_userPauseDoesNot() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val ctx = instrumentation.targetContext
        Api.init(ctx)
        // Android 15 audio-focus hardening denies focus to a
        // background process (procState 4, seen in CI logcat);
        // a foreground activity makes this a real player shape.
        val scenario = ActivityScenario.launch(MainActivity::class.java)
        Thread.sleep(3000)
        val wav = File(ctx.cacheDir, "focus-proof.wav")
        silentWav(wav)

        lateinit var player: ExoPlayer
        lateinit var watchdog: AudioFocusResume
        instrumentation.runOnMainSync {
            player = ExoPlayer.Builder(ctx)
                .setAudioAttributes(
                    androidx.media3.common.AudioAttributes.Builder()
                        .setUsage(C.USAGE_MEDIA)
                        .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
                        .build(),
                    /* handleAudioFocus = */ true,
                )
                .build()
            watchdog = AudioFocusResume(ctx, player).also { it.attach() }
            player.setMediaItem(MediaItem.fromUri(wav.toURI().toString()))
            player.prepare()
            player.play()
        }
        try {
            await("playing", 15_000) { mainBool(instrumentation) { player.isPlaying } }

            // "WhatsApp" takes permanent focus.
            val am = ctx.getSystemService(AudioManager::class.java)!!
            val thief = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build()
                )
                .build()
            val granted = am.requestAudioFocus(thief)
            assertTrue("thief focus granted=$granted",
                granted == AudioManager.AUDIOFOCUS_REQUEST_GRANTED)
            await("paused by focus loss", 10_000) { mainBool(instrumentation) { !player.playWhenReady } }

            // Call ends / other app stops: focus abandoned, watchdog
            // must reclaim playback without a tap.
            am.abandonAudioFocusRequest(thief)
            await("auto-resumed after focus loss", 20_000) { mainBool(instrumentation) { player.isPlaying } }
            Api.logProof("PROOF_FOCUS ok resumed-after-permanent-loss")

            // User pause wins: no auto-resume.
            instrumentation.runOnMainSync { player.pause() }
            Thread.sleep(6_000)
            assertFalse("user pause must stay paused", mainBool(instrumentation) { player.isPlaying })
            Api.logProof("PROOF_FOCUS ok user-pause-stays")
        } finally {
            instrumentation.runOnMainSync {
                watchdog.detach()
                player.release()
            }
            scenario.close()
        }
    }
}
