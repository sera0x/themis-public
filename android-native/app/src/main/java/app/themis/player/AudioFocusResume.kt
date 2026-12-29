package app.themis.player

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import androidx.media3.common.Player

/**
 * Balanced audio-focus policy (Excel 2026-12-22: "THEMIS fight
 * other audios for play. Cant it be good and balanced?").
 *
 * Media3 handleAudioFocus=true already covers the polite cases
 * and this class must not fight them:
 *  - transient loss (voice note, nav prompt): Media3 suppresses
 *    playback (playWhenReady stays true) and resumes on GAIN.
 *  - duckable loss: Media3 ducks its own volume and restores it
 *    on GAIN. No app volume hook is touched here -- player.volume
 *    belongs to the user/DJ, and a second duck layer would fight
 *    both.
 *
 * This watchdog only sees permanent AUDIOFOCUS_LOSS (Media3 sets
 * playWhenReady=false, reason AUDIO_FOCUS_LOSS, and no GAIN ever
 * comes back). The old watchdog reclaimed playback up to 3 times
 * per 5 min whenever the other app went quiet -- including when
 * another music/video app had intentionally taken over and then
 * paused briefly. That is the fight Excel heard. Now the loss
 * episode is classified by what is actually observed, and each
 * kind gets exactly one polite outcome:
 *
 * Mapped behavior (Excel Dec 29, Android206): other app open
 * with no audio = keep playing; voice note = duck/pause then
 * resume; call = pause then resume; video = pause, never
 * auto-resume over the video. The old timings broke the first
 * two: a silent permanent grab silenced THEMIS for ~4s
 * (1.5s first sample + 2.5s quiet confirm) and a long voice
 * note parked, then resumed 6s after it ended. Now:
 *
 *  - Call/VoIP observed (audio mode != MODE_NORMAL): wait the
 *    call out, then resume ONCE ~0.5s after mode is normal
 *    and quiet again.
 *  - Voice note observed (the only active playback is
 *    CONTENT_TYPE_SPEECH): wait it out the same way, resume
 *    ~0.5s after it stops. A transient/duckable voice note
 *    never reaches here: Media3 ducks/suppresses and resumes
 *    on GAIN itself, and the long-transient park below now
 *    exempts speech, so a minutes-long voice note resumes
 *    the instant it ends instead of parking.
 *  - Another music/video app observed sounding (non-speech
 *    active playback sustained while mode is normal):
 *    intentional takeover. PARK (bundle 186, Excel Dec 27:
 *    duck, pause, then he had to tap play). Stay paused while
 *    it sounds, deadline keeps extending, then auto-resume
 *    ONCE after 2.5s sustained quiet (not a clip gap).
 *  - Nothing observed sounding (idle app opening grabbed
 *    focus, or the interrupter already stopped): reclaim
 *    ONCE after ~0.75s total, so opening a silent app barely
 *    dents playback. If that app then starts sounding and
 *    retakes focus, the contested path parks instead.
 *  - Contested: a fresh permanent loss within 30s of our one
 *    auto-resume, with no user play in between, means the
 *    other app started sounding after all (video buffering).
 *    Park once and resume after its quiet; a second contested
 *    loss in a row yields for good instead of ping-ponging.
 *  - Long transient loss (Excel 2026-12-23, video): a video
 *    app holding AUDIOFOCUS_GAIN_TRANSIENT suppresses Media3
 *    (playWhenReady stays true) and Media3 auto-resumes the
 *    moment the clip ends -- straight into the next clip.
 *    Suppression sustained 3s in normal mode with non-speech
 *    audio sounding = video takeover: park (pause + arm this
 *    watchdog), then auto-resume once after sustained quiet.
 *    Short transient (voice note/nav) still resumes via
 *    Media3; speech and calls are exempt however long.
 *
 * A user/remote/noisy pause always wins: it disarms the episode
 * and bumps the generation so any stale timer no-ops. (While
 * focus-paused the UI shows Play, so a tap then is an explicit
 * play, which also resets the contested guard.)
 *
 * Providers are seams for AudioFocusProofTest: a real call mode
 * and a real second music app cannot be faked on the emulator,
 * so tests inject the observed signals while focus itself is
 * really taken by a second request.
 */
class AudioFocusResume(
    context: Context,
    private val player: Player,
    private val modeProvider: () -> Int = {
        context.getSystemService(AudioManager::class.java)?.mode
            ?: AudioManager.MODE_NORMAL
    },
    private val musicActiveProvider: () -> Boolean = {
        otherNonSpeechActive(context)
    },
    // Voice note / nav prompt: the only sounding playback is
    // speech. Exempts the long-transient park and gets the
    // fast quiet resume, never the takeover park.
    private val speechOnlyProvider: () -> Boolean = {
        otherSpeechOnly(context)
    },
    // 0.5.21 cold claim: false while an explicit tap's load is
    // still in flight and the other audio was already sounding
    // at tap time -- the tap was a deliberate takeover, so this
    // watchdog must not yield it away mid-load (the claim used
    // to expire during a long cold resolve and the item landed
    // paused; pause+play was the only cure). Audio that STARTED
    // after the tap still wins: the provider returns true then.
    private val yieldAllowed: () -> Boolean = { true },
    private val onYielded: () -> Unit = {},
) : Player.Listener {

    private val handler = Handler(Looper.getMainLooper())

    // Episode state; generation guards every posted timer.
    private var generation = 0
    private var armed = false
    private var deadlineMs = 0L
    private var callObserved = false
    private var speechObserved = false
    private var takeoverObserved = false
    private var expectingParkPause = false
    private var yieldedNotified = false
    private var musicStreak = 0
    private var quietSinceMs = 0L

    // Contested guard: when our last auto-resume happened, and
    // whether the user has pressed play since.
    private var lastAutoResumeMs = 0L
    private var userPlayedSinceAutoResume = true
    // Consecutive contested parks since the last user play /
    // uncontested episode; the second one yields for good.
    private var contestedParks = 0
    // player.play() reports reason USER_REQUEST even when we call
    // it, so our own resume must be told apart from a real tap.
    private var expectingAutoResume = false
    // Only arm when focus loss actually interrupted wanted
    // playback. If the user already paused, a later focus-loss
    // event (reason change with playWhenReady already false)
    // must not resurrect the music.
    private var wasPlayWhenReady = false
    // Long-transient (video) suppression watch generation.
    private var suppressionGeneration = 0

    private fun sample(gen: Int) {
        if (!armed || gen != generation) return
        if (player.playWhenReady) {
            disarm()
            return
        }
        val now = System.currentTimeMillis()
        val mode = modeProvider()
        val music = musicActiveProvider()
        val speech = !music && speechOnlyProvider()
        when {
            mode != AudioManager.MODE_NORMAL -> {
                // Call/VoIP: wait it out. The deadline keeps
                // extending while the call lasts, so a long call
                // still gets its one resume afterwards.
                if (!callObserved) {
                    callObserved = true
                    Api.logProof("focus-resume: call observed, waiting")
                }
                deadlineMs = now + ARM_MS
                musicStreak = 0
                quietSinceMs = 0L
            }
            speech -> {
                // Voice note holding permanent focus: wait it
                // out like a call, but it is not a takeover, so
                // the resume after it stops uses the fast quiet
                // confirm, not the takeover one.
                if (!speechObserved) {
                    speechObserved = true
                    Api.logProof(
                        "focus-resume: voice note observed, waiting")
                }
                deadlineMs = now + ARM_MS
                musicStreak = 0
                quietSinceMs = 0L
            }
            music -> {
                // Something else is sounding in normal mode.
                // Require a sustained streak so our own draining
                // stream or a short blip cannot fake a takeover.
                quietSinceMs = 0L
                musicStreak++
                if (musicStreak >= TAKEOVER_SAMPLES) {
                    takeoverObserved = true
                    // Parked for a long video/other app: keep the
                    // episode armed however long it sounds.
                    deadlineMs = now + ARM_MS
                    if (!yieldAllowed()) {
                        // Fresh explicit claim, other audio was
                        // already sounding at tap: reclaim once
                        // instead of yielding the tap away.
                        Api.logProof("focus-resume: takeover " +
                            "during fresh claim, reclaiming")
                        disarm()
                        expectingAutoResume = true
                        player.play()
                        return
                    }
                    if (!yieldedNotified) {
                        yieldedNotified = true
                        Api.logProof(
                            "focus-resume: other music takeover, parked")
                        onYielded()
                    }
                    // Stay armed: quiet branch resumes once.
                    handler.postDelayed({ sample(gen) }, SAMPLE_MS)
                    return
                }
            }
            else -> {
                musicStreak = 0
                if (quietSinceMs == 0L) quietSinceMs = now
                val quietNeeded = if (takeoverObserved)
                    TAKEOVER_QUIET_MS else QUIET_CONFIRM_MS
                if (now - quietSinceMs >= quietNeeded) {
                    // One recovery, then hands off. If focus is
                    // refused/taken again, the contested guard
                    // yields instead of retrying.
                    lastAutoResumeMs = now
                    userPlayedSinceAutoResume = false
                    Api.logProof(
                        "focus-resume: resume once kind=" +
                            if (callObserved) "call"
                            else if (takeoverObserved) "takeover"
                            else if (speechObserved) "voice-note"
                            else "idle")
                    disarm()
                    expectingAutoResume = true
                    // Bundle187: parked item may be dead/idle
                    // (proxy 503 wave); play() alone won't reopen
                    // it -- re-prepare so it re-resolves on-device.
                    if (player.playbackState ==
                            androidx.media3.common.Player.STATE_IDLE &&
                        player.mediaItemCount > 0) {
                        player.currentMediaItem?.mediaId
                            ?.takeIf { it.isNotBlank() }?.let {
                                OnDeviceResolver.clearNegative(
                                    it, Api.quality)
                            }
                        player.seekTo(
                            player.currentMediaItemIndex,
                            player.currentPosition)
                        player.prepare()
                    }
                    player.play()
                    return
                }
            }
        }
        if (now > deadlineMs) {
            Api.logProof("focus-resume: episode expired, yielding")
            disarm()
            return
        }
        handler.postDelayed({ sample(gen) }, SAMPLE_MS)
    }

    override fun onPlaybackSuppressionReasonChanged(reason: Int) {
        suppressionGeneration++
        if (reason !=
            Player.PLAYBACK_SUPPRESSION_REASON_TRANSIENT_AUDIO_FOCUS_LOSS) {
            return
        }
        val gen = suppressionGeneration
        fun check() {
            if (gen != suppressionGeneration) return
            if (!player.playWhenReady) return
            if (player.playbackSuppressionReason !=
                Player.PLAYBACK_SUPPRESSION_REASON_TRANSIENT_AUDIO_FOCUS_LOSS) {
                return
            }
            // Call, voice note, or a silent transient holder:
            // Media3 resume-on-GAIN is exactly right, however
            // long it lasts. Recheck instead of giving up, in
            // case the holder turns into sounding video (mode
            // back to normal, non-speech playback) while the
            // suppression is still on.
            if (modeProvider() != AudioManager.MODE_NORMAL ||
                speechOnlyProvider() ||
                !musicActiveProvider()) {
                handler.postDelayed({ check() },
                    VIDEO_SUPPRESSION_MS)
                return
            }
            if (!yieldAllowed()) {
                // Fresh explicit claim still loading: do not
                // yield it away; recheck (the claim is bounded
                // by the 35 s cold deadline, so this terminates).
                Api.logProof("focus-resume: long transient " +
                    "during fresh claim, holding")
                handler.postDelayed({ check() },
                    VIDEO_SUPPRESSION_MS)
                return
            }
            Api.logProof(
                "focus-resume: long transient video takeover, parked")
            onYielded()
            // Park: pause so Media3 does not resume into the next
            // clip on GAIN, but arm this watchdog first so the
            // pause is not read as a user pause. Quiet branch
            // auto-resumes once after sustained quiet.
            expectingParkPause = true
            takeoverObserved = true
            player.pause()
        }
        handler.postDelayed({ check() }, VIDEO_SUPPRESSION_MS)
    }

    override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
        val prevPlayWhenReady = wasPlayWhenReady
        wasPlayWhenReady = playWhenReady
        when {
            playWhenReady -> {
                if (expectingAutoResume) {
                    expectingAutoResume = false
                } else if (reason ==
                    Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST) {
                    // Explicit user intent resets every guard.
                    userPlayedSinceAutoResume = true
                    lastAutoResumeMs = 0L
                    contestedParks = 0
                }
                disarm()
            }
            reason ==
                Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS &&
                prevPlayWhenReady -> {
                expectingAutoResume = false
                val now = System.currentTimeMillis()
                val contested = !userPlayedSinceAutoResume &&
                    now - lastAutoResumeMs < CONTESTED_MS
                if (contested && contestedParks >= 1) {
                    // Second retake in a row: the other app
                    // clearly owns the stage. Yield for good
                    // instead of ping-ponging.
                    Api.logProof(
                        "focus-resume: contested again, yielding")
                    disarm()
                    return
                }
                if (contested) {
                    // We reclaimed from a silent grab and the
                    // app then started sounding (video finished
                    // buffering): park like a takeover and
                    // resume after its quiet, once.
                    contestedParks++
                    Api.logProof(
                        "focus-resume: contested, parking")
                } else {
                    contestedParks = 0
                }
                generation++
                val gen = generation
                armed = true
                callObserved = false
                speechObserved = false
                yieldedNotified = false
                takeoverObserved = contested
                musicStreak = 0
                quietSinceMs = 0L
                deadlineMs = now + ARM_MS
                // Short first-sample delay: classification reads
                // active playback configurations (our paused
                // track is already out of that list), so there
                // is no own-stream drain to wait out. A silent
                // grab is reclaimed ~0.75s after the loss.
                handler.postDelayed({ sample(gen) }, FIRST_SAMPLE_MS)
            }
            expectingParkPause -> {
                // Our own park pause (long-transient video): arm
                // the quiet watch instead of disarming.
                expectingParkPause = false
                generation++
                val gen = generation
                armed = true
                callObserved = false
                speechObserved = false
                yieldedNotified = true
                musicStreak = 0
                quietSinceMs = 0L
                deadlineMs =
                    System.currentTimeMillis() + ARM_MS
                handler.postDelayed({ sample(gen) }, FIRST_SAMPLE_MS)
            }
            // User pause, remote pause, noisy, end of item: the
            // listener's intent wins, never auto-resume.
            else -> disarm()
        }
    }

    fun attach() = player.addListener(this)

    fun detach() {
        disarm()
        suppressionGeneration++
        player.removeListener(this)
    }

    private fun disarm() {
        armed = false
        generation++
    }

    companion object {
        private const val FIRST_SAMPLE_MS = 250L
        private const val SAMPLE_MS = 250L
        // 3 samples x 250ms: other audio sounding for ~0.75s
        // of observed time is an intentional takeover, not a
        // blip. Classification reads active playback
        // configurations, so our own paused track cannot fake
        // the streak the way isMusicActive drain could.
        private const val TAKEOVER_SAMPLES = 3
        // Idle grab / call end / voice-note end: resume after
        // 0.5s of observed quiet (~0.75s after a silent grab).
        private const val QUIET_CONFIRM_MS = 500L
        // Takeover resume needs longer quiet: a gap between
        // clips must not resurrect THEMIS into the next clip,
        // but 6s read as "resumes late" (Dec 29).
        private const val TAKEOVER_QUIET_MS = 2_500L
        private const val ARM_MS = 10 * 60_000L
        private const val CONTESTED_MS = 30_000L
        // Transient suppression this long with non-speech
        // audio sounding is a video, not a voice note/nav
        // prompt (speech is exempt at any length).
        private const val VIDEO_SUPPRESSION_MS = 3_000L

        /**
         * Attributes of every currently sounding playback.
         * The public API anonymizes uid/pid, but usage and
         * content type survive, and our own track leaves the
         * list when focus loss pauses it -- so while armed,
         * a non-speech entry is another app sounding and a
         * speech-only list is a voice note. Null when the
         * query itself fails (caller falls back).
         */
        private fun activeAttributes(
            context: Context,
        ): List<AudioAttributes>? = runCatching {
            context.getSystemService(AudioManager::class.java)
                ?.activePlaybackConfigurations
                ?.map { it.audioAttributes }
        }.getOrNull()

        private fun otherNonSpeechActive(context: Context): Boolean {
            val active = activeAttributes(context)
                ?: return context
                    .getSystemService(AudioManager::class.java)
                    ?.isMusicActive == true
            if (active.any {
                    it.contentType !=
                        AudioAttributes.CONTENT_TYPE_SPEECH &&
                        (it.usage == AudioAttributes.USAGE_MEDIA ||
                            it.usage == AudioAttributes.USAGE_GAME ||
                            it.usage ==
                            AudioAttributes.USAGE_UNKNOWN)
                }) return true
            // No configurations visible at all but the music
            // stream is active: an OEM hiding other apps'
            // players, or our own stream still draining. The
            // takeover streak + quiet confirm sort the drain
            // out; never reclaim over a hidden video.
            return active.isEmpty() && context
                .getSystemService(AudioManager::class.java)
                ?.isMusicActive == true
        }

        private fun otherSpeechOnly(context: Context): Boolean {
            val active = activeAttributes(context) ?: return false
            return active.isNotEmpty() && active.all {
                it.contentType ==
                    AudioAttributes.CONTENT_TYPE_SPEECH
            }
        }
    }
}
