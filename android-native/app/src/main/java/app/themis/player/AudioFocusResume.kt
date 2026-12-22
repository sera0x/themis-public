package app.themis.player

import android.content.Context
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import androidx.media3.common.Player

/**
 * WhatsApp/other-app interruption resume (Android parity with the
 * iPhone build160 fix).
 *
 * Media3 handleAudioFocus=true already covers transient loss
 * (voice note, nav prompt): pause, then auto-resume on focus GAIN.
 * It does NOT cover permanent AUDIOFOCUS_LOSS -- a WhatsApp call or
 * another player taking AUDIOFOCUS_GAIN sets playWhenReady=false
 * with reason AUDIO_FOCUS_LOSS and no GAIN ever comes back, so the
 * music stayed dead until a manual tap (the Android twin of the
 * iPhone "open WhatsApp, music stops" bug).
 *
 * This watchdog arms only on that reason. A user/remote pause
 * disarms it, so manual pause always wins. While armed it
 * rechecks every 4s for up to 10 minutes and resumes only when
 * nothing else is sounding: audio mode back to MODE_NORMAL (no
 * call/VoIP) and no other music active. player.play() re-requests
 * focus through Media3, so a still-playing other app keeps it.
 * Auto-resumes are capped (3 per 5 min) so two apps can never
 * fight over focus in a loop.
 */
class AudioFocusResume(
    context: Context,
    private val player: Player,
) : Player.Listener {

    private val audioManager =
        context.getSystemService(AudioManager::class.java)
    private val handler = Handler(Looper.getMainLooper())
    private var armedUntilMs = 0L
    private var autoResumes = 0
    private var autoResumeWindowStartMs = 0L

    private val recheck = object : Runnable {
        override fun run() {
            if (player.playWhenReady) {
                disarm()
                return
            }
            if (System.currentTimeMillis() > armedUntilMs) {
                disarm()
                return
            }
            val callActive = audioManager?.mode != null &&
                audioManager.mode != AudioManager.MODE_NORMAL
            val otherMusic = audioManager?.isMusicActive == true
            if (!callActive && !otherMusic) {
                val now = System.currentTimeMillis()
                if (now - autoResumeWindowStartMs > WINDOW_MS) {
                    autoResumeWindowStartMs = now
                    autoResumes = 0
                }
                if (autoResumes >= MAX_AUTO_RESUMES) {
                    disarm()
                    return
                }
                autoResumes++
                Api.logProof("focus-resume: reclaiming playback " +
                    "attempt=$autoResumes")
                player.play()
                // If focus is taken again, onPlayWhenReadyChanged
                // re-arms; if play sticks, it disarms there.
                return
            }
            handler.postDelayed(this, RECHECK_MS)
        }
    }

    override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
        when {
            playWhenReady -> {
                if (reason == Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST) {
                    // Fresh user intent resets the fight cap.
                    autoResumes = 0
                    autoResumeWindowStartMs = 0L
                }
                disarm()
            }
            reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS -> {
                armedUntilMs = System.currentTimeMillis() + ARM_MS
                handler.removeCallbacks(recheck)
                handler.postDelayed(recheck, FIRST_RECHECK_MS)
            }
            // User pause, remote pause, noisy, end of item: the
            // listener's intent wins, never auto-resume.
            else -> disarm()
        }
    }

    fun attach() = player.addListener(this)

    fun detach() {
        disarm()
        player.removeListener(this)
    }

    private fun disarm() {
        armedUntilMs = 0L
        handler.removeCallbacks(recheck)
    }

    companion object {
        private const val FIRST_RECHECK_MS = 3_000L
        private const val RECHECK_MS = 4_000L
        private const val ARM_MS = 10 * 60_000L
        private const val WINDOW_MS = 5 * 60_000L
        private const val MAX_AUTO_RESUMES = 3
    }
}
