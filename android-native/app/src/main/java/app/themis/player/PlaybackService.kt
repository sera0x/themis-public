package app.themis.player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.ConnectivityManager
import android.net.Network
import android.os.Handler
import android.os.Looper
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import android.net.Uri
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.common.util.BitmapLoader
import android.os.Bundle
import androidx.media3.session.CommandButton
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import androidx.media3.session.SessionCommand
import androidx.media3.session.SessionResult
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import okhttp3.Request
import android.media.AudioManager
import android.widget.Toast
import org.json.JSONObject

/**
 * Background playback. ExoPlayer reads through the SAME OkHttp client
 * (and persistent cookie jar) as the API layer via OkHttpDataSource —
 * without this the session cookie never reaches /audio and every
 * track 401s. MediaSessionService supplies the media notification
 * (foregroundServiceType=mediaPlayback in the manifest); audio focus
 * and becoming-noisy (headphones unplugged) are handled by ExoPlayer.
 */
class PlaybackService : MediaSessionService() {
    private var session: MediaSession? = null
    private var retries = 0
    private val handler = Handler(Looper.getMainLooper())
    // Offline -> online recovery: bounded error retries exhaust
    // while offline and nothing used to resume when the network
    // came back (only a Next/Previous tap revived playback).
    private var networkDown = false
    private var awaitingNetwork = false
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    // Permanent audio-focus loss (WhatsApp call / other player)
    // resume watchdog; transient loss is Media3's own handling.
    private var focusResume: AudioFocusResume? = null
    // 0.5.21 parity watchdogs (PlaybackGuards owns verdicts):
    // ONE 35 s cold deadline from tap/advance (resolve +
    // recovery + proxy share it, losers cancelled by
    // generation, expiry = one honest skip/toast), an end
    // watchdog independent of the UI poll (position + frozen +
    // intent, Media3 STATE_ENDED included), and the pending
    // resume seek (seek after READY, verified, never seek-0).
    // The old 30 s stall watchdog started a second recovery
    // while the first resolve still ran and stacked past 90 s.
    private val coldGuard = ColdStartGuard()
    private val endWatchdog = EndWatchdog()
    private var tickCount = 0
    private var lastIsPlaying = false
    private var focusLostDuringClaim = false
    private val catalogueDurCache = mutableMapOf<String, Long>()
    // Bundle195 AutoMix dual deck (Metrolist shape, own code):
    // second ExoPlayer prepared fade+12s early with a queue
    // copy, equal-power ramp, session swap at fade end,
    // hard-cut fallback when the deck is not ready.
    private var dataSourceFactory: DefaultDataSource.Factory? = null
    private var deck: ExoPlayer? = null
    private var deckKey: String? = null
    private var fadeActive = false
    private var fadeStartAtMs = 0L
    private var fadeDurationMs = 0L
    private var fadeAudioEndMs = 0L
    private var fadeBaseVolume = 1f
    private var fadeOutgoingIndex = -1
    private var fadeBpmNote = ""

    private fun catalogueDurMs(p: Player): Long {
        val item = p.currentMediaItem ?: return 0L
        catalogueDurCache[item.mediaId]?.let { return it }
        val dur = runCatching {
            JSONObject(item.mediaMetadata.extras
                ?.getString("track_json").orEmpty())
                .optLong("duration_ms", 0L)
        }.getOrDefault(0L)
        if (dur > 0) catalogueDurCache[item.mediaId] = dur
        return dur
    }

    private fun beginCold(p: Player) {
        val id = p.currentMediaItem?.mediaId ?: return
        if (coldGuard.beginCold(id, System.currentTimeMillis())) {
            OnDeviceResolver.setColdDeadline(
                id, coldGuard.deadlineAtMs())
            Api.logProof("cold start id=$id " +
                "deadline=${ColdPolicy.TOTAL_MS}ms")
        }
    }

    private fun finishCold(reason: String) {
        val id = coldGuard.coldId ?: return
        val recovered = coldGuard.recoverWasFired
        val ms = coldGuard.finishCold(System.currentTimeMillis())
        OnDeviceResolver.clearColdDeadline(id)
        if (ms >= 0) {
            PlaybackDiag.coldStartMs = ms
            PlaybackDiag.claimAgeMs =
                coldGuard.claimAgeMs(System.currentTimeMillis())
            if (recovered) PlaybackDiag.coldRecovered++
            PlaybackDiag.save(this)
            Api.logProof("cold finish id=$id ms=$ms " +
                "recovered=$recovered reason=$reason")
        }
    }

    /** Apply / verify the pending resume seek. Seeks only from
     *  READY, verifies the landing, re-seeks on a miss, and
     *  never falls back to 0 (that was the force-close restart
     *  bug). Play intent is released only once landed. */
    private fun serviceResumeSeek(p: Player) {
        val pending = ResumeSeekState.pending ?: return
        val id = p.currentMediaItem?.mediaId ?: return
        if (pending.id != id) return
        val pos = p.currentPosition.coerceAtLeast(0)
        val now = System.currentTimeMillis()
        if (ResumePolicy.seekLanded(pos, pending.targetPosMs) &&
            pending.seekIssued) {
            PlaybackDiag.resumeSeekOk++
            PlaybackDiag.resumePosErrorMs =
                kotlin.math.abs(pos - pending.targetPosMs)
            PlaybackDiag.resumeFrozenMs = now - pending.registeredAtMs
            PlaybackDiag.save(this)
            Api.logProof("resume seek landed id=$id pos=$pos " +
                "target=${pending.targetPosMs} " +
                "frozen=${PlaybackDiag.resumeFrozenMs}ms")
            ResumeSeekState.clear(id)
            if (pending.playIntent) p.play()
            NowPlayingWidget.publishPosition(this, p)
            return
        }
        if (p.playbackState != Player.STATE_READY) return
        if (!pending.seekIssued) {
            pending.seekIssued = true
            pending.attempts++
            Api.logProof("resume seek issue id=$id " +
                "target=${pending.targetPosMs} from=$pos")
            p.seekTo(p.currentMediaItemIndex, pending.targetPosMs)
            return
        }
        if (ResumePolicy.shouldReseek(
                pos, pending.targetPosMs, pending.attempts)) {
            pending.attempts++
            Api.logProof("resume seek missed id=$id pos=$pos " +
                "target=${pending.targetPosMs} " +
                "attempt=${pending.attempts}")
            p.seekTo(p.currentMediaItemIndex, pending.targetPosMs)
            return
        }
        if (pos < pending.targetPosMs -
                ResumePolicy.RESEEK_IF_BEHIND_MS) {
            // Attempts exhausted: honest pause, saved position
            // stays protected in prefs for the next tap.
            PlaybackDiag.resumeSeekFail++
            PlaybackDiag.resumePosErrorMs =
                pending.targetPosMs - pos
            PlaybackDiag.resumeFrozenMs = now - pending.registeredAtMs
            PlaybackDiag.save(this)
            Api.logProof("resume seek failed id=$id pos=$pos " +
                "target=${pending.targetPosMs}")
            ResumeSeekState.clear(id)
            p.pause()
        }
    }

    private fun executeEndAction(p: Player, action: EndAction,
                                 wasEnded: Boolean) {
        if (action == EndAction.NONE) return
        val catDur = catalogueDurMs(p)
        PlaybackDiag.endQueueCount = p.mediaItemCount
        PlaybackDiag.endItemDurMs =
            if (catDur >= 15_000) catDur
            else p.duration.coerceAtLeast(0)
        if (wasEnded) PlaybackDiag.endEnded++
        else PlaybackDiag.endWatchdog++
        if (action == EndAction.RESTART ||
            action == EndAction.WRAP) PlaybackDiag.endRepeat++
        PlaybackDiag.save(this)
        Api.logProof("end watchdog action=$action ended=$wasEnded " +
            "id=${p.currentMediaItem?.mediaId} " +
            "pos=${p.currentPosition} cat=$catDur " +
            "stream=${p.duration} queue=${p.mediaItemCount} " +
            "repeat=${p.repeatMode}")
        when (action) {
            EndAction.NEXT -> {
                p.seekToNextMediaItem(); p.prepare(); p.play()
            }
            EndAction.RESTART -> {
                p.seekTo(p.currentMediaItemIndex, 0L); p.play()
            }
            EndAction.WRAP -> {
                p.seekTo(0, 0L); p.prepare(); p.play()
            }
            EndAction.PAUSE -> p.pause()
            EndAction.NONE -> Unit
        }
    }

    private fun evaluateEnd(p: Player) {
        val action = endWatchdog.evaluate(
            now = System.currentTimeMillis(),
            id = p.currentMediaItem?.mediaId,
            index = p.currentMediaItemIndex,
            count = p.mediaItemCount,
            posMs = p.currentPosition.coerceAtLeast(0),
            catDurMs = catalogueDurMs(p),
            streamDurMs = p.duration,
            isPlaying = p.isPlaying,
            playWhenReady = p.playWhenReady,
            state = p.playbackState,
            repeatMode = p.repeatMode,
            hasNext = p.hasNextMediaItem(),
        )
        executeEndAction(p, action,
            wasEnded = p.playbackState == Player.STATE_ENDED)
    }

    private val proofTicker = object : Runnable {
        override fun run() {
            session?.player?.let { p ->
                tickCount++
                val now = System.currentTimeMillis()
                // Widget resume position honest (<=5 s stale,
                // committed so a force-close cannot lose it).
                if (tickCount % 5 == 0) {
                    NowPlayingWidget.publishPosition(
                        this@PlaybackService, p)
                }
                // Cold deadline owner.
                val coldStuck = p.playWhenReady && !p.isPlaying &&
                    p.playbackState == Player.STATE_BUFFERING &&
                    p.currentPosition < 1_000 &&
                    p.mediaItemCount > 0
                if (coldStuck) {
                    if (!coldGuard.active) beginCold(p)
                    val id = coldGuard.coldId
                    when (coldGuard.action(now, stillCold = true)) {
                        ColdAction.RECOVER -> if (id != null) {
                            // Cancel the loser first: its late
                            // result/failure is discarded by
                            // generation, never cached over the
                            // recovery.
                            OnDeviceResolver.cancelResolve(
                                id, Api.quality)
                            OnDeviceResolver.evict(id, Api.quality)
                            OnDeviceResolver.clearNegative(
                                id, Api.quality)
                            OnDeviceResolver.markRecovery(id)
                            PlaybackDiag.coldWatchdog++
                            PlaybackDiag.claimAgeMs =
                                coldGuard.claimAgeMs(now)
                            PlaybackDiag.save(this@PlaybackService)
                            Api.logProof("cold watchdog recover " +
                                "id=$id age=${coldGuard.ageMs(now)}")
                            p.seekTo(p.currentMediaItemIndex, 0L)
                            p.prepare()
                            p.play()
                        }
                        ColdAction.EXPIRE -> if (id != null) {
                            OnDeviceResolver.cancelResolve(
                                id, Api.quality)
                            PlaybackDiag.coldExpired++
                            PlaybackDiag.claimAgeMs =
                                coldGuard.claimAgeMs(now)
                            PlaybackDiag.save(this@PlaybackService)
                            Api.logProof("cold deadline expired " +
                                "id=$id age=${coldGuard.ageMs(now)}")
                            finishCold("expired")
                            coldGuard.clearClaim()
                            if (p.hasNextMediaItem()) {
                                Toast.makeText(
                                    this@PlaybackService,
                                    "Couldn't start that song — skipped.",
                                    Toast.LENGTH_SHORT).show()
                                p.seekToNextMediaItem()
                                p.prepare()
                                p.play()
                            } else {
                                Toast.makeText(
                                    this@PlaybackService,
                                    "Couldn't start that song.",
                                    Toast.LENGTH_SHORT).show()
                                p.pause()
                            }
                        }
                        ColdAction.NONE -> Unit
                    }
                } else if (coldGuard.active &&
                    (p.isPlaying ||
                        p.playbackState == Player.STATE_READY)) {
                    finishCold("ready")
                }
                // Resume seek verification + end watchdog run
                // every second, independent of the UI poll.
                serviceResumeSeek(p)
                // During an AutoMix fade the outgoing deck is
                // supposed to reach its end; the end watchdog
                // must not seek it to next under the blend.
                if (!fadeActive) evaluateEnd(p)
                autoMixTick(p)
                if (p.isPlaying && tickCount % 5 == 0) {
                    Api.logProof(
                        "pos=${p.currentPosition} dur=${p.duration} " +
                            "id=${p.currentMediaItem?.mediaId} idx=${p.currentMediaItemIndex} " +
                            "queue=${p.mediaItemCount} playing=true"
                    )
                }
            }
            handler.postDelayed(this, 1000)
        }
    }


    @OptIn(UnstableApi::class)
    private fun buildPlayer(handleAudioFocus: Boolean): ExoPlayer =
        ExoPlayer.Builder(this)
            .setRenderersFactory(ParityRenderersFactory(this))
            .setMediaSourceFactory(DefaultMediaSourceFactory(
                dataSourceFactory!!))
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
                    .build(),
                handleAudioFocus,
            )
            .setHandleAudioBecomingNoisy(handleAudioFocus)
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build()

    private fun attachPlayerListener(p: ExoPlayer) {
        p.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                if (session?.player !== p) return
                if (state == Player.STATE_READY) {
                    retries = 0
                    awaitingNetwork = false
                    // Cold load landed inside its deadline; the
                    // claim re-asserts if focus was lost mid-load
                    // (item ready but paused was the pause+play
                    // bug -- the claim stays fresh while loading).
                    finishCold("ready")
                    serviceResumeSeek(p)
                    val id = p.currentMediaItem?.mediaId
                    if (!p.playWhenReady &&
                        focusLostDuringClaim &&
                        coldGuard.claimExplicit &&
                        !coldGuard.userPausedAfterClaim &&
                        coldGuard.claimId == id &&
                        coldGuard.claimAgeMs(
                            System.currentTimeMillis()) <=
                            ColdPolicy.TOTAL_MS) {
                        Api.logProof("cold claim re-assert play " +
                            "id=$id")
                        p.play()
                    }
                    focusLostDuringClaim = false
                    // Diag must not keep showing a stale 2004 after
                    // playback recovered.
                    if (PlaybackDiag.lastExoError.isNotBlank()) {
                        PlaybackDiag.lastExoError = ""
                        PlaybackDiag.save(this@PlaybackService)
                    }
                }
                // Ready/ended flips the widget PLAYING/PAUSED truth
                // and re-saves queue+position for resume.
                if (state == Player.STATE_READY ||
                    state == Player.STATE_ENDED) {
                    NowPlayingWidget.publish(
                        this@PlaybackService, p,
                        playingOverride = if (state == Player.STATE_ENDED)
                            false else null)
                }
                // No-song rule: playback ended / queue cleared
                // restores the user's lock wallpaper (art
                // persists while a song is loaded and paused;
                // 0.5.58 stop-loss: ENDED restores even with the
                // played-out queue still loaded, replay
                // re-applies via isPlaying/transition).
                if (state == Player.STATE_ENDED ||
                    (state == Player.STATE_IDLE &&
                        p.mediaItemCount == 0)) {
                    LockscreenArt.restoreOriginal(
                        this@PlaybackService, "playback-ended")
                }
                Api.logProof("state=$state pos=${p.currentPosition} id=${p.currentMediaItem?.mediaId}")
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (session?.player !== p) return
                lastIsPlaying = isPlaying
                if (isPlaying) finishCold("playing")
                NowPlayingWidget.publish(this@PlaybackService, p)
                // Bundle200 parity (iOS still-first + pause/resume
                // re-assert): full-screen lock art must hold paused
                // and playing, and turning the toggle on mid-track
                // applies on the next pause/resume. No-op when off
                // or already applied for this track/wallpaper.
                LockscreenArt.applyIfEnabled(this@PlaybackService,
                    p.currentMediaItem?.mediaMetadata?.artworkUri
                        ?.toString(),
                    p.currentMediaItem?.mediaId)
            }

            override fun onPlayWhenReadyChanged(
                playWhenReady: Boolean, reason: Int) {
                if (session?.player !== p) return
                val now = System.currentTimeMillis()
                val id = p.currentMediaItem?.mediaId
                if (playWhenReady &&
                    reason == Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST) {
                    // Explicit tap: claim stays fresh while its
                    // load is in flight. Other-audio-at-tap is
                    // sampled only when we were not the ones
                    // sounding.
                    val musicActive = runCatching {
                        getSystemService(AudioManager::class.java)
                            ?.isMusicActive == true
                    }.getOrDefault(false)
                    coldGuard.claim(id, now, explicit = true,
                        musicActive = musicActive && !lastIsPlaying)
                    focusLostDuringClaim = false
                    if (p.currentPosition < 1_000 &&
                        p.playbackState != Player.STATE_READY) {
                        beginCold(p)
                    }
                } else if (!playWhenReady &&
                    reason == Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST) {
                    coldGuard.userPaused()
                    // Pause position committed immediately.
                    NowPlayingWidget.publishPosition(
                        this@PlaybackService, p)
                } else if (!playWhenReady &&
                    reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS &&
                    coldGuard.claimFresh(now, id,
                        loadInFlight = coldGuard.active)) {
                    focusLostDuringClaim = true
                }
            }

            override fun onPositionDiscontinuity(
                oldPosition: Player.PositionInfo,
                newPosition: Player.PositionInfo, reason: Int) {
                if (session?.player !== p) return
                // Seek / transition position persisted (commit)
                // so force-close resumes where the listener is.
                if (reason == Player.DISCONTINUITY_REASON_SEEK) {
                    NowPlayingWidget.publishPosition(
                        this@PlaybackService, p)
                }
            }

            override fun onMediaMetadataChanged(
                metadata: androidx.media3.common.MediaMetadata,
            ) {
                if (session?.player !== p) return
                // Late metadata (title/art) must reach the widget,
                // not just track transitions.
                NowPlayingWidget.publish(this@PlaybackService, p)
                // Paused cold-restore: artwork metadata can land
                // after the transition, so re-assert lock art here
                // too (bundle200 still-first, paused included).
                LockscreenArt.applyIfEnabled(this@PlaybackService,
                    metadata.artworkUri?.toString(),
                    p.currentMediaItem?.mediaId)
            }

            override fun onMediaItemTransition(item: MediaItem?, reason: Int) {
                if (session?.player !== p) return
                retries = 0
                val now = System.currentTimeMillis()
                // Track change cancels the previous track's
                // in-flight resolve loser and its cold deadline.
                val prevColdId = coldGuard.coldId
                if (prevColdId != null &&
                    prevColdId != item?.mediaId) {
                    OnDeviceResolver.cancelResolve(
                        prevColdId, Api.quality)
                    finishCold("transition")
                }
                // A pending resume seek for another track is
                // stale once the listener moves on.
                if (ResumeSeekState.pending?.id != item?.mediaId) {
                    ResumeSeekState.clear()
                }
                // Explicit tap (UI/widget registered it) vs
                // auto-advance claim: only the tap blocks
                // yielding, and only against audio that was
                // already sounding at tap time.
                if (ExplicitClaimState.consume(item?.mediaId, now)) {
                    coldGuard.claim(item?.mediaId, now,
                        explicit = true,
                        musicActive =
                            ExplicitClaimState.musicActiveAtTap)
                    focusLostDuringClaim = false
                } else if (p.playWhenReady) {
                    coldGuard.claim(item?.mediaId, now,
                        explicit = false, musicActive = false)
                }
                if (p.playWhenReady &&
                    p.currentPosition < 1_000) {
                    beginCold(p)
                }
                NowPlayingWidget.publish(this@PlaybackService, p)
                refreshLikeButton()
                // Opt-in full-screen lock art (default off): cover
                // becomes the lock wallpaper. No-op when off.
                LockscreenArt.applyIfEnabled(this@PlaybackService,
                    item?.mediaMetadata?.artworkUri?.toString(),
                    item?.mediaId)
                Api.logProof("transition reason=$reason id=${item?.mediaId} idx=${p.currentMediaItemIndex}")
                // Preload/resolve the next track while this one plays.
                val next = p.currentMediaItemIndex + 1
                if (next < p.mediaItemCount) {
                    p.getMediaItemAt(next).mediaId.takeIf { it.isNotBlank() }
                        ?.takeUnless { Downloads.isDownloaded(it) }
                        ?.let { Api.prepare(it)
                            OnDeviceResolver.preload(this@PlaybackService, it, Api.quality) }
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                if (session?.player !== p) {
                    // Incoming deck failed before the swap:
                    // abort the blend, hard cut stays honest.
                    if (p === deck) abortCrossfade("deck error ${error.errorCode}")
                    return
                }
                Api.logProof("error code=${error.errorCode} msg=${error.message}")
                // Network-class failure: if the bounded retries
                // below exhaust while still offline, connectivity
                // returning must resume this song by itself.
                if (error.errorCode in setOf(
                        PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
                        PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT,
                        PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS,
                        PlaybackException.ERROR_CODE_IO_UNSPECIFIED)) {
                    awaitingNetwork = true
                }
                PlaybackDiag.lastExoError =
                    "ExoPlayer ${error.errorCode} ${error.errorCodeName}"
                PlaybackDiag.save(this@PlaybackService)
                // The HTTP refusal may be wrapped (2004
                // BAD_HTTP_STATUS with the response code in the
                // cause chain); walk the chain, not just .cause.
                var cause: Throwable? = error.cause
                while (cause != null &&
                    cause !is HttpDataSource.InvalidResponseCodeException) {
                    cause = cause.cause
                }
                if (cause is HttpDataSource.InvalidResponseCodeException &&
                    cause.responseCode == 401 &&
                    p.currentMediaItem?.localConfiguration?.uri
                        ?.host?.contains("googlevideo") != true
                ) {
                    // Session died mid-playback: stop and route to login.
                    p.pause()
                    Api.onUnauthorized()
                    return
                }
                // Refused stream URL (403/404/410): the cached
                // googlevideo URL is dead. Evict it and re-resolve
                // with the other client on the retry instead of
                // re-opening the same cached URL (the old retry
                // loop did that 3x). The probe in the resolver
                // should catch most of these before playback; this
                // covers URLs refused after the probe passed.
                if (cause is HttpDataSource.InvalidResponseCodeException &&
                    cause.responseCode in setOf(403, 404, 410) &&
                    retries < 3
                ) {
                    retries++
                    val videoId = p.currentMediaItem
                        ?.localConfiguration?.uri
                        ?.getQueryParameter("video_id")
                        ?: p.currentMediaItem?.mediaId
                    val evicted = videoId?.takeIf { it.isNotBlank() }
                        ?.let { OnDeviceResolver.evict(it, Api.quality) }
                    Api.logProof("refused HTTP ${cause.responseCode} " +
                        "evicted=$evicted id=$videoId retry=$retries")
                    val pos = p.currentPosition
                    handler.postDelayed({
                        if (session?.player === p) {
                            p.seekTo(p.currentMediaItemIndex, pos)
                            p.prepare()
                            p.play()
                        }
                    }, 1000L * retries)
                    return
                }
                // Resume-seek failure: re-seek to the saved
                // position, NEVER to 0 -- the seek-0 fallback
                // below was the force-close restart-from-start
                // bug. Attempts exhausted = honest pause with
                // the saved position still protected in prefs.
                val pendingResume = ResumeSeekState.pending
                if (pendingResume != null &&
                    pendingResume.id ==
                        p.currentMediaItem?.mediaId) {
                    if (pendingResume.attempts <
                        ResumePolicy.MAX_SEEK_ATTEMPTS) {
                        pendingResume.attempts++
                        pendingResume.seekIssued = true
                        Api.logProof("resume seek error retry " +
                            "id=${pendingResume.id} " +
                            "target=${pendingResume.targetPosMs} " +
                            "attempt=${pendingResume.attempts}")
                        handler.postDelayed({
                            if (session?.player === p) {
                                p.seekTo(
                                    p.currentMediaItemIndex,
                                    pendingResume.targetPosMs)
                                p.prepare()
                                if (!pendingResume.playIntent)
                                    p.pause()
                            }
                        }, 600L)
                    } else {
                        PlaybackDiag.resumeSeekFail++
                        PlaybackDiag.save(this@PlaybackService)
                        ResumeSeekState.clear(pendingResume.id)
                        p.pause()
                    }
                    return
                }
                // Cold deadline bounds error retries: no retry
                // chain may stack past the single 35 s deadline;
                // expiry in the ticker owns the honest skip.
                if (coldGuard.active &&
                    coldGuard.ageMs(System.currentTimeMillis()) >=
                        ColdPolicy.TOTAL_MS) {
                    Api.logProof("cold error past deadline, " +
                        "no retry id=${coldGuard.coldId}")
                    return
                }
                // Bundle201: song cut past 1 minute -- retry
                // resuming AT the cut position (re-prepare
                // re-resolves the stream) up to 5 times
                // before any skip; never seek to 0 / restart.
                if (p.currentPosition > 60_000 && retries < 5) {
                    retries++
                    val cutPos = p.currentPosition
                    Api.logProof("cut past 1min resume retry " +
                        "pos=$cutPos retry=$retries " +
                        "id=${p.currentMediaItem?.mediaId}")
                    handler.postDelayed({
                        if (session?.player === p) {
                            p.seekTo(p.currentMediaItemIndex,
                                cutPos)
                            p.prepare(); p.play()
                        }
                    }, 1000L * retries)
                    return
                }
                // Seek-into-stream failure (hook seek): fall back to 0
                // once so the song actually plays instead of dying at
                // a fake position. Only early (<1min) positions.
                if (retries == 0 && p.currentPosition > 5_000 &&
                    p.currentPosition <= 60_000) {
                    retries++
                    handler.postDelayed({
                        if (session?.player === p) {
                            p.seekTo(p.currentMediaItemIndex, 0L)
                            p.prepare(); p.play()
                        }
                    }, 600L)
                    return
                }
                if (retries < 3) {
                    retries++
                    val pos = p.currentPosition
                    handler.postDelayed({
                        if (session?.player === p) {
                            p.seekTo(p.currentMediaItemIndex, pos)
                            p.prepare()
                            p.play()
                        }
                    }, 3000L * retries)
                }
            }
        })
    }

    private fun bindFocusResume(p: Player) {
        focusResume?.detach()
        focusResume = AudioFocusResume(
            this, p,
            yieldAllowed = {
                coldGuard.yieldAllowed(
                    System.currentTimeMillis(),
                    p.currentMediaItem?.mediaId,
                    loadInFlight = coldGuard.active,
                    musicActiveNow = runCatching {
                        getSystemService(AudioManager::class.java)
                            ?.isMusicActive == true
                    }.getOrDefault(false),
                )
            },
            onYielded = {
                if (coldGuard.active ||
                    coldGuard.claimAgeMs(
                        System.currentTimeMillis()) <=
                        ColdPolicy.TOTAL_MS) {
                    PlaybackDiag.coldYielded++
                    PlaybackDiag.save(this)
                }
            },
        ).also { it.attach() }
    }

    /** track_json extras of a queue item (bpm/camelot/duration). */
    private fun itemJson(item: MediaItem?): JSONObject? =
        runCatching {
            JSONObject(item?.mediaMetadata?.extras
                ?.getString("track_json").orEmpty())
        }.getOrNull()

    private fun releaseDeck() {
        deck?.let { runCatching { it.stop() }; it.release() }
        deck = null; deckKey = null
    }

    /** Abort a prepared/running blend: incoming deck dies,
     *  outgoing volume restored, natural hard cut takes over. */
    private fun abortCrossfade(reason: String) {
        val wasActive = fadeActive
        fadeActive = false; AutoMixState.active = false
        handler.removeCallbacks(fadeRamp)
        releaseDeck()
        if (wasActive) session?.player?.let {
            if (it.volume != fadeBaseVolume)
                it.volume = fadeBaseVolume }
        if (wasActive) Api.logProof(
            "[THEMIS-MIX] automix aborted: $reason")
    }

    private val fadeRamp = object : Runnable {
        override fun run() {
            val out = session?.player ?: return
            val inc = deck ?: return
            if (!fadeActive) return
            // User/focus pause, track change, seek-back or the
            // toggle going off mid-fade: abort honestly, never
            // fade to silence or keep two decks running.
            when {
                !Api.autoMixOn -> return abortCrossfade("toggled off")
                !out.playWhenReady ->
                    return abortCrossfade("outgoing paused")
                out.currentMediaItemIndex != fadeOutgoingIndex ->
                    return abortCrossfade("outgoing track changed")
                out.currentPosition <
                    fadeAudioEndMs - fadeDurationMs - 4_000 ->
                    return abortCrossfade("seeked back")
            }
            val t = ((System.currentTimeMillis() - fadeStartAtMs)
                .toFloat() / fadeDurationMs).coerceIn(0f, 1f)
            // Equal-power: cos out / sin in, no midpoint dip.
            val angle = t * (Math.PI / 2).toFloat()
            out.volume = fadeBaseVolume * kotlin.math.cos(angle)
            inc.volume = fadeBaseVolume * kotlin.math.sin(angle)
            if (t >= 1f) finishCrossfade(out, inc)
            else handler.postDelayed(this, 50)
        }
    }

    @OptIn(UnstableApi::class)
    private fun finishCrossfade(out: Player, inc: ExoPlayer) {
        fadeActive = false; AutoMixState.active = false
        handler.removeCallbacks(fadeRamp)
        // Sync queue tail appended (FlowMix refill) after the
        // deck copy was made, plus repeat/shuffle as they are
        // now, so the swap loses nothing.
        if (out.mediaItemCount > inc.mediaItemCount) {
            val tail = (inc.mediaItemCount until out.mediaItemCount)
                .map { out.getMediaItemAt(it) }
            inc.addMediaItems(tail)
        }
        inc.repeatMode = out.repeatMode
        inc.shuffleModeEnabled = out.shuffleModeEnabled
        out.pause()
        session?.setPlayer(inc)
        // The deck was built focus-free so it could sound
        // alongside the outgoing track; now it owns playback,
        // so it takes audio focus + becoming-noisy over.
        inc.setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
                .build(), true)
        inc.setHandleAudioBecomingNoisy(true)
        inc.volume = fadeBaseVolume
        ParityAudio.audioSessionId = inc.audioSessionId
        bindFocusResume(inc)
        val doneId = inc.currentMediaItem?.mediaId
        val doneIdx = inc.currentMediaItemIndex
        deck = null; deckKey = null
        if (out !== inc) out.release()
        retries = 0
        NowPlayingWidget.publish(this, inc)
        LockscreenArt.applyIfEnabled(this,
            inc.currentMediaItem?.mediaMetadata?.artworkUri
                ?.toString(), doneId)
        // Warm the track after this one, like a transition does.
        val next = doneIdx + 1
        if (next < inc.mediaItemCount) {
            inc.getMediaItemAt(next).mediaId
                .takeIf { it.isNotBlank() }
                ?.takeUnless { Downloads.isDownloaded(it) }
                ?.let { Api.prepare(it); OnDeviceResolver.preload(this@PlaybackService, it, Api.quality) }
        }
        Api.logProof("[THEMIS-MIX] automix crossfade done " +
            "fadeMs=$fadeDurationMs $fadeBpmNote id=$doneId " +
            "idx=$doneIdx queue=${inc.mediaItemCount}")
    }

    /** 1s service tick: prepare the incoming deck fade+12s
     *  before the audio end, start the ramp at fade start.
     *  Guards (iOS parity): AutoMix on, playing, repeat-one
     *  never blends, same-album sequenced tracks never blend,
     *  short tracks (<20s either side, or <30s audio end)
     *  excluded, deck not ready in time = hard cut. */
    @OptIn(UnstableApi::class)
    private fun autoMixTick(p: Player) {
        if (fadeActive) return
        if (!Api.autoMixOn || !p.isPlaying ||
            p.repeatMode == Player.REPEAT_MODE_ONE) {
            if (deck != null) releaseDeck()
            return
        }
        val nextIdx = p.nextMediaItemIndex
        if (nextIdx == C.INDEX_UNSET ||
            nextIdx == p.currentMediaItemIndex) {
            if (deck != null) releaseDeck()
            return
        }
        val curItem = p.currentMediaItem ?: return
        val nextItem = p.getMediaItemAt(nextIdx)
        // Same-album guard: album-sequenced tracks play as the
        // album made them (Metrolist/SimpMusic keep-continuous).
        val curAlbum = curItem.mediaMetadata.albumTitle
            ?.toString()?.trim().orEmpty()
        val nextAlbum = nextItem.mediaMetadata.albumTitle
            ?.toString()?.trim().orEmpty()
        if (curAlbum.isNotEmpty() && curAlbum == nextAlbum) {
            if (deck != null) releaseDeck()
            return
        }
        val catDur = catalogueDurMs(p)
        val streamDur = p.duration.takeIf { it > 0 } ?: 0L
        val audioEnd = when {
            catDur >= 15_000 && streamDur > 0 ->
                minOf(catDur, streamDur)
            catDur >= 15_000 -> catDur
            else -> streamDur
        }
        if (audioEnd <= 30_000) return
        val nextDur = itemJson(nextItem)
            ?.optLong("duration_ms", 0L) ?: 0L
        if (nextDur in 1..20_000) return
        val curJson = itemJson(curItem)
        val nextJson = itemJson(nextItem)
        fun bpmOf(o: JSONObject?): Int? =
            o?.optInt("bpm", 0)?.takeIf { it > 0 }
        val curBpm = bpmOf(curJson)
        val nextBpm = bpmOf(nextJson)
        var fadeMs = AutoMixMath.durationMs(curBpm, nextBpm,
            curJson?.optStr("camelot")?.ifBlank { null },
            nextJson?.optStr("camelot")?.ifBlank { null })
        // Never eat more than a third of the outgoing track.
        fadeMs = minOf(fadeMs, audioEnd / 3)
        if (fadeMs < 3_000) return
        val remain = audioEnd - p.currentPosition.coerceAtLeast(0)
        val key = "${curItem.mediaId}|$nextIdx|${nextItem.mediaId}"
        if (remain > fadeMs + 12_000) {
            if (deck != null && deckKey != key) releaseDeck()
            return
        }
        if (deck == null || deckKey != key) {
            releaseDeck()
            val inc = buildPlayer(handleAudioFocus = false)
            attachPlayerListener(inc)
            val items = (0 until p.mediaItemCount)
                .map { p.getMediaItemAt(it) }
            inc.setMediaItems(items, nextIdx, 0L)
            inc.repeatMode = p.repeatMode
            inc.shuffleModeEnabled = p.shuffleModeEnabled
            inc.volume = 0f
            inc.playWhenReady = false
            inc.prepare()
            deck = inc; deckKey = key
            fadeBpmNote = "bpm=$curBpm->$nextBpm"
            Api.logProof("[THEMIS-MIX] automix deck prepared " +
                "remain=$remain fadeMs=$fadeMs $fadeBpmNote " +
                "next=${nextItem.mediaId}")
        }
        if (remain > fadeMs) return
        val inc = deck ?: return
        if (inc.playbackState != Player.STATE_READY) {
            // Not ready: give it until the last 1.5s, then the
            // natural hard cut owns the transition.
            if (remain <= 1_500) {
                Api.logProof("[THEMIS-MIX] automix deck not " +
                    "ready remain=$remain state=" +
                    "${inc.playbackState}; hard cut")
                releaseDeck()
            }
            return
        }
        fadeDurationMs = remain.coerceAtLeast(1_000)
        fadeAudioEndMs = audioEnd
        fadeOutgoingIndex = p.currentMediaItemIndex
        fadeBaseVolume = p.volume.takeIf { it > 0f } ?: 1f
        fadeStartAtMs = System.currentTimeMillis()
        fadeActive = true; AutoMixState.active = true
        inc.volume = 0f
        inc.play()
        handler.post(fadeRamp)
        Api.logProof("[THEMIS-MIX] automix crossfade start " +
            "fadeMs=$fadeDurationMs $fadeBpmNote " +
            "from=${curItem.mediaId} to=${nextItem.mediaId}")
    }

    @UnstableApi
    override fun onCreate() {
        super.onCreate()
        Api.init(this)
        // Lockscreen player (0.5.8, Media3 pattern): explicit
        // provider, ID 2001 (messages own 2101-2103; Media3's
        // default 1001 collided with them and XOS rendered
        // nothing), LOW-importance public channel, Kubai stat icon.
        runCatching {
            val nm = getSystemService(NotificationManager::class.java)
            if (nm?.getNotificationChannel("themis_playback") == null) {
                nm?.createNotificationChannel(NotificationChannel(
                    "themis_playback", "Playback",
                    NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Now playing controls"
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                    setShowBadge(false)
                })
            }
        }
        // 0.5.56 custom THEMIS notification provider (was
        // DefaultMediaNotificationProvider): own layout,
        // prev/play/next/heart, colorized, art. ID 2001 and
        // channel unchanged.
        // One loader shared by notification + session (was two
        // instances, each caching the same 960x1280 art).
        val bitmapLoader = ThemisBitmapLoader(this)
        setMediaNotificationProvider(
            ThemisMediaNotificationProvider(
                this, bitmapLoader,
                likeCommand.customAction) { toggleCurrentLike() })
        OnDeviceResolver.init(this)
        Downloads.init(this)
        LocalImports.init(this)
        // DefaultDataSource wraps OkHttp: http(s) keeps the session
        // cookie jar, file/content URIs (downloads, proof queue) work too.
        // Device-first: /audio?video_id=… items resolve on-device
        // (ANDROID_VR/VISIONOS race, iPhone parity) and ExoPlayer
        // fetches the googlevideo URL directly with the winning
        // client's headers. Resolve failure falls back to the
        // server /audio proxy unchanged.
        val upstream = OkHttpDataSource.Factory(Api.client)
            .setUserAgent("THEMIS-Android/0.2")
        // SimpMusic pattern: googlevideo is fetched through a
        // dedicated clean OkHttp (no app session cookie jar, 30s
        // timeouts), never the API client. The server-proxy
        // fallback keeps Api.client so its session cookie reaches
        // /audio.
        val streamClient = okhttp3.OkHttpClient.Builder()
            .connectTimeout(30, java.util.concurrent.TimeUnit.SECONDS)
            .readTimeout(30, java.util.concurrent.TimeUnit.SECONDS)
            .build()
        val streamUpstream = OkHttpDataSource.Factory(streamClient)
        val resolvingFactory = DataSource.Factory {
            ResolvingDataSource(this@PlaybackService,
                upstream, streamUpstream)
        }
        dataSourceFactory = DefaultDataSource.Factory(
            this, resolvingFactory)
        val player = buildPlayer(handleAudioFocus = true)
        // Visualizer FFT taps this session (parity12).
        ParityAudio.audioSessionId = player.audioSessionId

        attachPlayerListener(player)

        val openApp = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java)
                .setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        bindFocusResume(player)
        session = MediaSession.Builder(this, player)
            .setSessionActivity(openApp)
            // Bundle203: heart like action on the media
            // notification / lockscreen (custom command +
            // custom layout button, filled when liked).
            // 0.5.58: customLayout alone never reached the
            // Android 13+ lockscreen (Excel Dec 30 photo: no
            // heart) -- system media controls render from
            // mediaButtonPreferences slots, so prev/play/next/
            // heart are declared there too (heart = overflow,
            // the only custom slot the platform passes on).
            .setCallback(likeCallback)
            .setCustomLayout(listOf(likeButton()))
            .setMediaButtonPreferences(mediaButtons())
            // Authenticated 1280 artwork for lockscreen/full art:
            // the default loader fetches artworkUri with no session
            // cookie, so /artwork 401'd and the lockscreen was blank.
            .setBitmapLoader(bitmapLoader)
            .build()
        handler.postDelayed(proofTicker, 1000)
        val cm = getSystemService(ConnectivityManager::class.java)
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onLost(network: Network) { networkDown = true }
            override fun onUnavailable() { networkDown = true }
            override fun onAvailable(network: Network) {
                if (!networkDown) return
                networkDown = false
                handler.post {
                    // Failed downloads retry themselves on regain.
                    if (Downloads.records.value.any {
                            it.status == DownloadStatus.ERROR }) {
                        Downloads.retryFailed()
                    }
                    if (!awaitingNetwork) return@post
                    awaitingNetwork = false
                    retries = 0
                    val player = session?.player ?: return@post
                    if (player.mediaItemCount == 0) return@post
                    // Reload the held song at its position -- what
                    // Next/Previous was doing by hand. Play only if
                    // the listener still wants playback; a user
                    // pause (playWhenReady=false) just re-prepares.
                    val pos = player.currentPosition
                    player.seekTo(player.currentMediaItemIndex, pos)
                    player.prepare()
                    if (player.playWhenReady) player.play()
                    Api.logProof("network restored: resume idx=" +
                        "${player.currentMediaItemIndex} pos=$pos")
                }
            }
        }
        networkCallback = callback
        runCatching { cm?.registerDefaultNetworkCallback(callback) }
    }

    // ---- Bundle203 notification/lockscreen heart ----
    private val likeCommand =
        SessionCommand("app.themis.player.LIKE", Bundle.EMPTY)

    private fun likedIds(): Set<String> =
        getSharedPreferences("themis", MODE_PRIVATE)
            .getStringSet("liked_ids", emptySet()) ?: emptySet()

    private fun currentLiked(): Boolean {
        val id = session?.player?.currentMediaItem?.mediaId
        return id != null && id in likedIds()
    }

    private fun likeButton(): CommandButton {
        val liked = currentLiked()
        // Lane B (Dec 30): three reasons the heart never
        // showed on the XOS lockscreen in 0.5.58.
        // 1. Builder() left icon = ICON_UNDEFINED; system
        //    controllers that render by icon constant (the
        //    Metrolist/InnerTune pattern is Builder(
        //    ICON_HEART_*) + custom drawable) drop it.
        // 2. setEnabled(currentMediaItem != null) was false
        //    at session-build time (session field still
        //    null), so the first published preferences
        //    carried a disabled heart. Always enabled;
        //    toggleCurrentLike() already no-ops with no item.
        // 3. SLOT_OVERFLOW alone loses on surfaces that
        //    flatten to back/central/forward + overflow
        //    only when overflow is named -- name the
        //    secondary slots too, overflow first.
        return CommandButton.Builder(
            if (liked) CommandButton.ICON_HEART_FILLED
            else CommandButton.ICON_HEART_UNFILLED)
            .setDisplayName(if (liked) "Unlike" else "Like")
            .setIconResId(if (liked) R.drawable.ic_heart_filled
                else R.drawable.ic_heart)
            .setSessionCommand(likeCommand)
            .setSlots(
                CommandButton.SLOT_OVERFLOW,
                CommandButton.SLOT_BACK_SECONDARY,
                CommandButton.SLOT_FORWARD_SECONDARY)
            .setEnabled(true)
            .build()
    }

    /** Lockscreen/notification transport + heart, slot-declared
     *  for Android 13+ system media controls. Main thread only
     *  (reads player state via likeButton). */
    // Heart FIRST: overflow is priority order, surfaces
    // take custom actions from the front; transport slots
    // are reserved by slot, not list position, so prev/
    // play/next keep their places. Icon constants on
    // every button (see likeButton) so no controller
    // sees ICON_UNDEFINED.
    private fun mediaButtons(): List<CommandButton> = listOf(
        likeButton(),
        CommandButton.Builder(CommandButton.ICON_PREVIOUS)
            .setDisplayName("Previous")
            .setIconResId(R.drawable.ic_notif_prev)
            .setPlayerCommand(
                Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
            .setSlots(CommandButton.SLOT_BACK)
            .build(),
        CommandButton.Builder(CommandButton.ICON_PLAY)
            .setDisplayName("Play/Pause")
            .setIconResId(R.drawable.ic_notif_play)
            .setPlayerCommand(Player.COMMAND_PLAY_PAUSE)
            .setSlots(CommandButton.SLOT_CENTRAL)
            .build(),
        CommandButton.Builder(CommandButton.ICON_NEXT)
            .setDisplayName("Next")
            .setIconResId(R.drawable.ic_notif_next)
            .setPlayerCommand(
                Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
            .setSlots(CommandButton.SLOT_FORWARD)
            .build(),
    )

    /** Refresh the heart glyph (track change / like flip). */
    fun refreshLikeButton() {
        runCatching {
            session?.setCustomLayout(listOf(likeButton()))
            session?.setMediaButtonPreferences(mediaButtons())
        }
    }

    private val likeCallback = object : MediaSession.Callback {
        override fun onConnect(
            session: MediaSession,
            controller: MediaSession.ControllerInfo,
        ): MediaSession.ConnectionResult {
            val commands = MediaSession.ConnectionResult
                .DEFAULT_SESSION_COMMANDS.buildUpon()
                .add(likeCommand).build()
            return MediaSession.ConnectionResult
                .AcceptedResultBuilder(session)
                .setAvailableSessionCommands(commands)
                .setCustomLayout(listOf(likeButton()))
                .setMediaButtonPreferences(mediaButtons())
                .build()
        }

        override fun onCustomCommand(
            session: MediaSession,
            controller: MediaSession.ControllerInfo,
            customCommand: SessionCommand,
            args: Bundle,
        ): ListenableFuture<SessionResult> {
            if (customCommand.customAction ==
                    "app.themis.player.LIKE") {
                toggleCurrentLike()
            }
            return SettableFuture.create<SessionResult>().apply {
                set(SessionResult(SessionResult.RESULT_SUCCESS))
            }
        }
    }

    private fun toggleCurrentLike() {
        val item = session?.player?.currentMediaItem ?: return
        val track = runCatching {
            Track.from(JSONObject(item.mediaMetadata.extras
                ?.getString("track_json").orEmpty()))
        }.getOrNull() ?: return
        val vid = track.videoId ?: return
        if (LocalImports.isLocal(vid)) return
        // Optimistic flip, server verdict reconciles.
        val prefs = getSharedPreferences("themis", MODE_PRIVATE)
        val before = likedIds()
        prefs.edit().putStringSet("liked_ids",
            if (vid in before) before - vid else before + vid)
            .apply()
        refreshLikeButton()
        Thread {
            val liked = runCatching {
                kotlinx.coroutines.runBlocking {
                    Api.toggleLike(track)
                }
            }.getOrNull()
            handler.post {
                if (liked != null) {
                    val now = likedIds()
                    prefs.edit().putStringSet("liked_ids",
                        if (liked) now + vid else now - vid)
                        .apply()
                } else {
                    prefs.edit().putStringSet("liked_ids", before)
                        .apply()
                }
                refreshLikeButton()
                Api.logProof("notification like id=$vid " +
                    "liked=$liked")
            }
        }.start()
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = session

    override fun onTaskRemoved(rootIntent: Intent?) {
        val player = session?.player
        // Paused + swiped away: service stops below, but the saved
        // queue/position lets the widget resume the last track.
        player?.let { NowPlayingWidget.publish(this, it) }
        if (player == null || !player.playWhenReady || player.mediaItemCount == 0) {
            stopSelf()
        }
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        networkCallback?.let { cb ->
            runCatching {
                getSystemService(ConnectivityManager::class.java)
                    ?.unregisterNetworkCallback(cb)
            }
        }
        networkCallback = null
        focusResume?.detach()
        focusResume = null
        // Widget keeps the last track, paused.
        session?.player?.let { NowPlayingWidget.publish(this, it, playingOverride = false) }
        handler.removeCallbacksAndMessages(null)
        deck?.release(); deck = null; deckKey = null
        fadeActive = false; AutoMixState.active = false
        // Service gone = no song: restore original lock wallpaper.
        LockscreenArt.restoreOriginal(this, "service-destroy")
        session?.run { player.release(); release() }
        session = null
        super.onDestroy()
    }
}


/** Rewrites THEMIS /audio requests to a device-resolved googlevideo
 *  URL (with client headers) when resolve succeeds; otherwise passes
 *  the original server-proxy request through untouched.
 *
 *  Song cache (0.5.11, PlayerCache): a chunk already on disk plays
 *  with NO resolve and NO network -- replay/offline/weak-net no
 *  longer re-downloads a song already heard. A chunk fetched from
 *  googlevideo is written to the cache under videoId+quality (never
 *  the signed URL, which expires). The server-proxy fallback
 *  bypasses the cache: it can serve a different rendition, and its
 *  bytes must never mix into a googlevideo cache entry. */
@UnstableApi
private class ResolvingDataSource(
    private val ctx: android.content.Context,
    private val upstreamFactory: DataSource.Factory,
    private val streamUpstreamFactory: DataSource.Factory,
) : DataSource {
    private var active: DataSource? = null
    private var pendingListener: TransferListener? = null

    override fun addTransferListener(transferListener: TransferListener) {
        pendingListener = transferListener
        active?.addTransferListener(transferListener)
    }

    private fun activate(source: DataSource): DataSource {
        pendingListener?.let { source.addTransferListener(it) }
        active = source
        return source
    }

    override fun open(dataSpec: DataSpec): Long {
        val uri = dataSpec.uri
        val videoId = uri.getQueryParameter("video_id")
        val isThemisAudio = uri.path?.endsWith("/audio") == true &&
            !videoId.isNullOrBlank()
        if (isThemisAudio && videoId != null) {
            // SimpMusic chunking: cap each open at 5 MiB so
            // ExoPlayer re-opens (and re-checks cache / re-resolves
            // from the URL cache) per chunk instead of one unbounded
            // googlevideo GET, which the CDN refuses/throttles
            // mid-stream (ExoPlayer 2004 after a passing probe).
            val chunk = PlayerCache.chunkLength(dataSpec)
            val cache = runCatching { PlayerCache.get(ctx) }.getOrNull()
            val key = PlayerCache.key(videoId, Api.quality)
            if (cache != null && PlayerCache.isChunkCached(
                    cache, key, dataSpec.position, chunk)) {
                PlaybackDiag.cacheHits++
                PlaybackDiag.cacheMb = cache.cacheSpace / (1024 * 1024)
                PlaybackDiag.save(ctx)
                Api.logProof("cache hit id=$videoId " +
                    "pos=${dataSpec.position} " +
                    "cacheBytes=${cache.cacheSpace}")
                val cached = activate(PlayerCache.dataSource(
                    cache, key,
                    DataSource.Factory { NoNetworkDataSource() }))
                return cached.open(dataSpec.buildUpon()
                    .setKey(key).setLength(chunk).build())
            }
            val resolved = runCatching {
                OnDeviceResolver.resolveBlocking(ctx, videoId, Api.quality)
            }.getOrNull()
            if (resolved != null) {
                val rewritten = dataSpec.buildUpon()
                    .setUri(Uri.parse(resolved.url))
                    .setHttpRequestHeaders(resolved.headers)
                    .setKey(key)
                    .setLength(chunk)
                    .build()
                if (cache == null) {
                    val direct = activate(
                        streamUpstreamFactory.createDataSource())
                    return direct.open(rewritten)
                }
                PlaybackDiag.cacheMisses++
                PlaybackDiag.cacheMb = cache.cacheSpace / (1024 * 1024)
                PlaybackDiag.save(ctx)
                val caching = activate(PlayerCache.dataSource(
                    cache, key, streamUpstreamFactory))
                val opened = caching.open(rewritten)
                // True total for final-chunk cache detection: from
                // Content-Range when present, else a short final
                // chunk proves EOF at position+opened.
                val total = PlayerCache.totalFromHeaders(
                    caching.responseHeaders)
                    ?: if (opened in 0 until chunk)
                        dataSpec.position + opened else null
                if (total != null) {
                    PlayerCache.rememberTotal(cache, key, total)
                }
                Api.logProof("cache miss id=$videoId " +
                    "pos=${dataSpec.position} " +
                    "cacheBytes=${cache.cacheSpace}")
                return opened
            }
            Api.logProof("resolve fallback to server proxy id=$videoId")
            // Server is last resort (0.5.15): if the proxy itself
            // refuses (bot-check 503 class -- the stuck spinner),
            // one honest on-device retry with the negative cache
            // cleared, instead of ExoPlayer retrying the dead
            // proxy. Only then surface the proxy error.
            // 0.5.21: the proxy open is bounded by what is left
            // of the single cold deadline (Api.client read
            // timeout is 90 s -- the proxy alone could stack
            // past the whole cold budget).
            val coldRemaining =
                OnDeviceResolver.coldRemainingMs(videoId)
            if (coldRemaining in 0..500) {
                throw java.io.IOException(
                    "cold deadline before proxy id=$videoId")
            }
            val proxyFactory = if (coldRemaining > 500) {
                OkHttpDataSource.Factory(
                    Api.client.newBuilder()
                        .callTimeout(coldRemaining,
                            java.util.concurrent.TimeUnit.MILLISECONDS)
                        .build())
                    .setUserAgent("THEMIS-Android/0.2")
            } else upstreamFactory
            try {
                val proxy = activate(proxyFactory.createDataSource())
                return proxy.open(dataSpec)
            } catch (e: Exception) {
                PlaybackDiag.lastError =
                    "server proxy refused: ${e.message}".take(160)
                PlaybackDiag.save(ctx)
                Api.logProof("server proxy refused id=$videoId " +
                    "err=${e.message}; on-device retry")
                OnDeviceResolver.clearNegative(videoId, Api.quality)
                // Recovery re-resolve: 12 s budget, never a second
                // full chain (0.5.18 deadline parity), and never
                // past the single cold deadline (0.5.21).
                val retry = runCatching {
                    OnDeviceResolver.resolveBlocking(
                        ctx, videoId, Api.quality,
                        OnDeviceResolver.RECOVERY_BUDGET_MS,
                        deadlineAtMs =
                            if (OnDeviceResolver.coldDeadlineId ==
                                videoId)
                                OnDeviceResolver.coldDeadlineAtMs
                            else 0L)
                }.getOrNull() ?: throw e
                val rewritten = dataSpec.buildUpon()
                    .setUri(Uri.parse(retry.url))
                    .setHttpRequestHeaders(retry.headers)
                    .setLength(PlayerCache.chunkLength(dataSpec))
                    .build()
                val direct = activate(
                    streamUpstreamFactory.createDataSource())
                return direct.open(rewritten)
            }
        }
        val proxy = activate(upstreamFactory.createDataSource())
        return proxy.open(dataSpec)
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int =
        active?.read(buffer, offset, length) ?: -1

    override fun getUri(): Uri? = active?.uri

    override fun getResponseHeaders(): Map<String, List<String>> =
        active?.responseHeaders ?: emptyMap()

    override fun close() {
        active?.close()
        active = null
    }
}

/** Media3 BitmapLoader through Api's authenticated OkHttp client
 *  (session cookie jar), centre-cropped TALL 3:4 at 960x1280 for
 *  the lockscreen / full-screen art (bundle200 parity with the
 *  iOS tall shape; square art rendered as a small card). The
 *  media session asks for this bitmap on metadata publish, paused
 *  cold-restore included, so full-screen art never waits for
 *  playback. Cached by URI; launcher art is the fallback so the
 *  notification never renders icon-only. */
@UnstableApi
private class ThemisBitmapLoader(
    private val ctx: android.content.Context,
) : BitmapLoader {
    // Byte-capped, not count-capped: one 960x1280 ARGB bitmap
    // is ~4.9MB, so the old 8-entry cache retained ~39MB.
    // 12MB holds current + previous + next art.
    private val cache = object :
        android.util.LruCache<String, Bitmap>(12 * 1024 * 1024) {
        override fun sizeOf(key: String, value: Bitmap): Int =
            value.byteCount
    }

    override fun supportsMimeType(mimeType: String): Boolean = true

    override fun decodeBitmap(data: ByteArray): ListenableFuture<Bitmap> {
        val future = SettableFuture.create<Bitmap>()
        Thread {
            val bmp = runCatching {
                BitmapFactory.decodeByteArray(data, 0, data.size)
            }.getOrNull()
            if (bmp != null) future.set(fullscreenArt(bmp))
            else future.setException(
                IllegalArgumentException("undecodable artwork"))
        }.apply { isDaemon = true }.start()
        return future
    }

    override fun loadBitmap(uri: Uri): ListenableFuture<Bitmap> {
        val key = uri.toString()
        // Imported local art is a file on this phone, not a URL
        // OkHttp can fetch.
        if (uri.scheme == "file") {
            val fileFuture = SettableFuture.create<Bitmap>()
            Thread {
                val out = runCatching {
                    uri.path?.let { BitmapFactory.decodeFile(it) }
                }.getOrNull()?.let { fullscreenArt(it) }
                    ?: fallback()
                if (out != null) fileFuture.set(out)
                else fileFuture.setException(
                    IllegalStateException("artwork load failed"))
            }.apply { isDaemon = true }.start()
            return fileFuture
        }
        cache.get(key)?.let {
            return com.google.common.util.concurrent.Futures
                .immediateFuture(it)
        }
        val future = SettableFuture.create<Bitmap>()
        Thread {
            val bmp = runCatching {
                Api.client.newCall(Request.Builder().url(key).build())
                    .execute().use { resp ->
                        if (!resp.isSuccessful) null
                        else resp.body?.byteStream()?.use {
                            BitmapFactory.decodeStream(it)
                        }
                    }
            }.getOrNull()
            val out = bmp?.let { fullscreenArt(it) } ?: fallback()
            if (out != null) {
                // Cache real art only: caching the fallback
                // logo pinned it to this track after one
                // transient fetch failure.
                if (bmp != null) cache.put(key, out)
                future.set(out)
            } else {
                future.setException(
                    IllegalStateException("artwork load failed"))
            }
        }.apply { isDaemon = true }.start()
        return future
    }

    private fun fallback(): Bitmap? = runCatching {
        BitmapFactory.decodeResource(ctx.resources, R.mipmap.ic_launcher)
            ?.let { fullscreenArt(it) }
    }.getOrNull()

    /** Centre-crop (fill, never stretch) to tall 3:4, scaled to
     *  960x1280. A square 1280 cover crops to exactly 960x1280,
     *  so no upscale blur on the normal path. */
    private fun fullscreenArt(src: Bitmap): Bitmap {
        val targetW = 960
        val targetH = 1280
        val target = targetW.toFloat() / targetH.toFloat()
        val cur = src.width.toFloat() / src.height.toFloat()
        val cropped = if (cur > target) {
            val cw = (src.height * target).toInt()
                .coerceIn(1, src.width)
            Bitmap.createBitmap(src, (src.width - cw) / 2, 0,
                cw, src.height)
        } else {
            val ch = (src.width / target).toInt()
                .coerceIn(1, src.height)
            Bitmap.createBitmap(src, 0, (src.height - ch) / 2,
                src.width, ch)
        }
        return if (cropped.width == targetW &&
            cropped.height == targetH) cropped
            else Bitmap.createScaledBitmap(cropped,
                targetW, targetH, true)
    }
}
