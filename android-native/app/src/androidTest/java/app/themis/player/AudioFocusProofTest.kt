package app.themis.player

import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicInteger

/**
 * Balanced audio-focus proof (CI emulator API 35), Excel
 * 2026-12-22 "THEMIS fight other audios for play":
 *  - transient loss: Media3 pauses/suppresses, resumes on GAIN
 *  - duckable loss: music keeps playing (ducked), no pause
 *  - call/VoIP: resume exactly once after the call ends
 *  - other-music takeover: park, no reclaim while sounding,
 *    auto-resume once after sustained quiet (bundle 186),
 *    other app then pauses/abandons; explicit play restarts
 *  - idle focus grab (nothing sounding): recover exactly
 *    once, fast (~0.75s, Android206 silent-app keep-playing)
 *  - long voice note (speech): transient never parks however
 *    long, resumes on GAIN; permanent waits, then fast resume
 *  - manual pause: never auto-resumes
 *
 * Focus itself is really taken by a second request from this
 * process. The observed signals (call mode / other music
 * sounding) are injected through AudioFocusResume's provider
 * seams: a real WhatsApp call and a real second music app
 * cannot be faked on the emulator. Only Excel's Xiaomi proves
 * those exact paths.
 */
class AudioFocusProofTest {

    private fun silentWav(file: File, seconds: Int = 120) {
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

    private class Fixture(
        val instrumentation: android.app.Instrumentation,
        val ctx: android.content.Context,
        val scenario: ActivityScenario<MainActivity>,
        val player: ExoPlayer,
        val watchdog: AudioFocusResume,
        val playTransitions: AtomicInteger,
    ) {
        @Volatile var fakeMode = AudioManager.MODE_NORMAL
        @Volatile var fakeMusicActive = false
        @Volatile var fakeSpeechOnly = false

        fun mainBool(block: () -> Boolean): Boolean {
            var result = false
            instrumentation.runOnMainSync { result = block() }
            return result
        }

        fun isPlaying() = mainBool { player.isPlaying }
        fun playWhenReady() = mainBool { player.playWhenReady }

        fun takeFocus(gain: Int): AudioFocusRequest {
            val am = ctx.getSystemService(AudioManager::class.java)!!
            val req = AudioFocusRequest.Builder(gain)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build()
                )
                .build()
            val granted = am.requestAudioFocus(req)
            assertTrue("thief focus granted=$granted",
                granted == AudioManager.AUDIOFOCUS_REQUEST_GRANTED)
            return req
        }

        fun abandon(req: AudioFocusRequest) {
            ctx.getSystemService(AudioManager::class.java)
                ?.abandonAudioFocusRequest(req)
        }

        fun close() {
            instrumentation.runOnMainSync {
                watchdog.detach()
                player.release()
            }
            scenario.close()
        }
    }

    private fun fixture(): Fixture {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val ctx = instrumentation.targetContext
        Api.init(ctx)
        // Android 15 audio-focus hardening denies focus to a
        // background process; a foreground activity makes this a
        // real player shape.
        val scenario = ActivityScenario.launch(MainActivity::class.java)
        Thread.sleep(3000)
        val wav = File(ctx.cacheDir, "focus-proof.wav")
        silentWav(wav)

        lateinit var fx: Fixture
        lateinit var player: ExoPlayer
        lateinit var watchdog: AudioFocusResume
        val transitions = AtomicInteger(0)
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
            // Providers read the fixture's fakes; fx is assigned
            // below before any focus loss can be sampled.
            watchdog = AudioFocusResume(
                ctx, player,
                modeProvider = { fx.fakeMode },
                musicActiveProvider = { fx.fakeMusicActive },
                speechOnlyProvider = { fx.fakeSpeechOnly },
            ).also { it.attach() }
            player.addListener(object : Player.Listener {
                override fun onPlayWhenReadyChanged(
                    playWhenReady: Boolean, reason: Int,
                ) {
                    if (playWhenReady) transitions.incrementAndGet()
                }
            })
            player.setMediaItem(MediaItem.fromUri(wav.toURI().toString()))
            player.prepare()
            player.play()
        }
        fx = Fixture(instrumentation, ctx, scenario, player,
            watchdog, transitions)
        await("playing", 15_000) { fx.isPlaying() }
        transitions.set(0)
        return fx
    }

    @Test
    fun transientLossResumes_duckKeepsPlaying() {
        val fx = fixture()
        try {
            val transient = fx.takeFocus(
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
            await("suppressed by transient loss", 10_000) {
                !fx.isPlaying()
            }
            assertTrue("transient loss keeps playWhenReady",
                fx.playWhenReady())
            fx.abandon(transient)
            await("resumed after transient loss", 15_000) {
                fx.isPlaying()
            }
            Api.logProof("PROOF_FOCUS ok transient-resume")

            val duck = fx.takeFocus(
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            Thread.sleep(3_000)
            assertTrue("duckable loss keeps playing (ducked)",
                fx.isPlaying())
            fx.abandon(duck)
            Thread.sleep(1_000)
            assertTrue("still playing after duck ends", fx.isPlaying())
            Api.logProof("PROOF_FOCUS ok duck-keeps-playing")
        } finally {
            fx.close()
        }
    }

    @Test
    fun callResumesExactlyOnceAfterCallEnds() {
        val fx = fixture()
        try {
            fx.fakeMode = AudioManager.MODE_IN_COMMUNICATION
            val call = fx.takeFocus(AudioManager.AUDIOFOCUS_GAIN)
            await("paused by call focus loss", 10_000) {
                !fx.playWhenReady()
            }
            Thread.sleep(7_000)
            assertFalse("no resume during call", fx.isPlaying())
            assertEquals("no auto-resume during call", 0,
                fx.playTransitions.get())

            fx.fakeMode = AudioManager.MODE_NORMAL
            fx.fakeMusicActive = false
            fx.abandon(call)
            await("resumed after call", 20_000) { fx.isPlaying() }
            Thread.sleep(3_000)
            assertEquals("exactly one auto-resume after call", 1,
                fx.playTransitions.get())
            Api.logProof("PROOF_FOCUS ok call-resume-once")
        } finally {
            fx.close()
        }
    }

    @Test
    fun otherMusicTakeoverParks_autoResumesAfterQuiet() {
        val fx = fixture()
        try {
            fx.fakeMusicActive = true
            val other = fx.takeFocus(AudioManager.AUDIOFOCUS_GAIN)
            await("paused by takeover", 10_000) { !fx.playWhenReady() }
            Thread.sleep(8_000)
            assertFalse("parked during other music", fx.isPlaying())
            assertEquals("no reclaim during takeover", 0,
                fx.playTransitions.get())

            // Other app stops: sustained quiet (2.5s, was 6s
            // until Android206) auto-resumes once, no tap.
            fx.fakeMusicActive = false
            fx.abandon(other)
            await("auto-resumed after takeover quiet", 25_000) {
                fx.isPlaying()
            }
            Thread.sleep(3_000)
            assertEquals("exactly one auto-resume", 1,
                fx.playTransitions.get())
            Api.logProof("PROOF_FOCUS ok takeover-park-resume")
        } finally {
            fx.close()
        }
    }

    @Test
    fun idleFocusGrabRecoversExactlyOnce() {
        val fx = fixture()
        try {
            // Permanent grab, nothing sounding (idle app opening).
            // The thief keeps holding focus silently: THEMIS
            // recovers once after the quiet confirmation.
            val idle = fx.takeFocus(AudioManager.AUDIOFOCUS_GAIN)
            await("paused by idle grab", 10_000) { !fx.playWhenReady() }
            await("recovered once after quiet", 20_000) {
                fx.isPlaying()
            }
            Thread.sleep(3_000)
            assertEquals("exactly one recovery", 1,
                fx.playTransitions.get())
            fx.abandon(idle)
            Api.logProof("PROOF_FOCUS ok idle-resume-once")
            Api.logProof(
                "PROOF_FOCUS ok resumed-after-permanent-loss")
        } finally {
            fx.close()
        }
    }

    @Test
    fun longVoiceNoteNeverParks_resumesOnGain() {
        val fx = fixture()
        try {
            // Transient voice note longer than the 3s video
            // park check: speech is exempt, playWhenReady must
            // stay true (Media3 suppression), resume on GAIN.
            fx.fakeSpeechOnly = true
            val note = fx.takeFocus(
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
            await("suppressed by voice note", 10_000) {
                !fx.isPlaying()
            }
            Thread.sleep(7_000)
            assertTrue("long voice note must not park",
                fx.playWhenReady())
            fx.fakeSpeechOnly = false
            fx.abandon(note)
            await("resumed after voice note", 15_000) {
                fx.isPlaying()
            }
            Api.logProof("PROOF_FOCUS ok voice-note-no-park")

            // Permanent voice-note grab: wait while speech
            // sounds, fast resume once it stops.
            fx.playTransitions.set(0)
            fx.fakeSpeechOnly = true
            val note2 = fx.takeFocus(AudioManager.AUDIOFOCUS_GAIN)
            await("paused by voice note grab", 10_000) {
                !fx.playWhenReady()
            }
            Thread.sleep(3_000)
            assertFalse("no resume over voice note", fx.isPlaying())
            assertEquals("no reclaim over voice note", 0,
                fx.playTransitions.get())
            fx.fakeSpeechOnly = false
            fx.abandon(note2)
            await("resumed after voice note ends", 15_000) {
                fx.isPlaying()
            }
            Api.logProof("PROOF_FOCUS ok voice-note-permanent")
        } finally {
            fx.close()
        }
    }

    @Test
    fun manualPauseStaysPaused() {
        val fx = fixture()
        try {
            fx.instrumentation.runOnMainSync { fx.player.pause() }
            val thief = fx.takeFocus(AudioManager.AUDIOFOCUS_GAIN)
            Thread.sleep(1_000)
            fx.abandon(thief)
            Thread.sleep(7_000)
            assertFalse("manual pause must stay paused",
                fx.isPlaying())
            assertEquals("no auto-resume after manual pause", 0,
                fx.playTransitions.get())
            Api.logProof("PROOF_FOCUS ok user-pause-stays")
        } finally {
            fx.close()
        }
    }
}
