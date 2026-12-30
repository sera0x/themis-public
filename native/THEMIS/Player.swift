import AVFoundation
import CallKit
import CoreMedia
import MediaPlayer
import Observation
import UIKit
import WidgetKit

/// The playback engine. One AVPlayer, a queue of tracks, the now playing
/// entry the lock screen reads, and the remote commands it sends back.
///
/// This is the whole reason for a native build: audio comes out of AVPlayer
/// under an explicit `.playback` session, so it keeps running when the app is
/// backgrounded or the screen is locked, which a WKWebView cannot promise.
@MainActor
@Observable
final class Player {
    /// Real process start (sysctl), NOT Date() in a static let: a static
    /// let is lazy-initialised on first access, which was the first
    /// checkWidgetCommands() drain itself -- so processLaunchedAt was
    /// "now", every command's ts was < it, and the first widget tap
    /// after any launch was silently eaten. That is why the widget
    /// looked inert whenever the app was not already running.
    static let processLaunchedAt: Double = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        if sysctl(&mib, 4, &info, &size, nil, 0) == 0 {
            let t = info.kp_proc.p_starttime
            return Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000
        }
        return Date().timeIntervalSince1970
    }()
    static let shared = Player()

    // Two players, like the web's two audio elements: a real crossfade
    // needs two sounds at once. `player` is always the active one, so every
    // existing call site keeps working unchanged.
    private let playerA = AVPlayer()
    private let playerB = AVPlayer()
    private var activeIsA = true
    private var player: AVPlayer { activeIsA ? playerA : playerB }
    private var idlePlayer: AVPlayer { activeIsA ? playerB : playerA }
    private var timeObserverPlayer: AVPlayer?
    private(set) var isCrossfading = false
    private var crossfadeTask: Task<Void, Never>?
    /// Bundle 184: bumped by every Settings setter below. Those
    /// settings are computed UserDefaults reads, so @Observable
    /// never saw them change and Settings toggles did not move
    /// instantly (knob waited for an unrelated redraw, same class
    /// as playbackRateVersion). SettingsView reads this in body.
    private(set) var settingsVersion = 0
    /// Bundle 184: in a Circle as GUEST, the queue is the host's
    /// only -- no horizon refill, no FlowMix/radio top-up on this
    /// phone (guest queue diverged from the room). Set by
    /// CircleStore on adopt/leave/ended. Host refills as normal
    /// and posts the queue; guest tail waits for host state.
    var circleGuestMode = false
    /// Bundle 184: approved Circle suggestions are one-off.
    /// While one plays, refill/reseed must NOT adopt its genre:
    /// seed from the host track/context pinned at approve time,
    /// so the queue returns to the previous host genre after it.
    private var circleSuggestionIds: Set<String> = []
    private var circlePinnedSeed: Track?
    func playNextCircleSuggestion(_ track: Track) {
        if circlePinnedSeed == nil { circlePinnedSeed = current }
        circleSuggestionIds.insert(track.id)
        playNext(track)
    }
    private var currentIsCircleSuggestion: Bool {
        current.map { circleSuggestionIds.contains($0.id) } ?? false
    }

    var crossfadeSeconds: Double {
        get {
            // Default is 6s, not 0: UserDefaults.double returns 0 for a
            // key that was never set, which made crossfade look broken
            // out of the box (it was simply off). An explicit Off (0)
            // still works.
            if UserDefaults.standard.object(forKey: "themis.crossfade") == nil {
                return 6.0
            }
            return UserDefaults.standard.double(forKey: "themis.crossfade")
        }
        set { UserDefaults.standard.set(newValue, forKey: "themis.crossfade"); settingsVersion += 1 }
    }
    /// AutoMix DJ transition (SimpMusic math in AutoMix.swift):
    /// long beat-quantised blend, tempo ramp, DJ filter sweep.
    /// Legacy: the old Settings toggle stored crossfade >= 8.
    var autoMixOn: Bool {
        get {
            if let v = UserDefaults.standard.object(forKey: "themis.autoMix") as? Bool { return v }
            // Default on (ordered before freeze); only an explicit
            // legacy crossfade Off (0) keeps it off.
            if UserDefaults.standard.object(forKey: "themis.crossfade") != nil {
                return crossfadeSeconds > 0
            }
            return true
        }
        set { UserDefaults.standard.set(newValue, forKey: "themis.autoMix"); settingsVersion += 1 }
    }
    private(set) var autoMixMeta: [String: AutoMix.Meta] = [:]
    private var autoMixMetaWanted: Set<String> = []
    var currentAutoMixMeta: AutoMix.Meta? {
        current?.videoId.flatMap { autoMixMeta[$0] }
    }
    var nextAutoMixMeta: AutoMix.Meta? {
        queue.indices.contains(index + 1) ? queue[index + 1].videoId.flatMap { autoMixMeta[$0] } : nil
    }
    /// Planned blend length for current -> next, seconds.
    var autoMixFadeSeconds: Double {
        Double(AutoMix.durationMs(cur: currentAutoMixMeta, next: nextAutoMixMeta)) / 1000
    }
    var autoMixPlan: AutoMix.TransitionPlan? {
        guard let structure = currentAutoMixMeta?.structure else { return nil }
        return AutoMix.plan(outgoing: structure, incoming: nextAutoMixMeta?.structure,
                            durationMs: Int64(AutoMix.durationMs(cur: currentAutoMixMeta, next: nextAutoMixMeta)),
                            outgoingSpeedRatio: AutoMix.speedRatio(cur: currentAutoMixMeta, next: nextAutoMixMeta))
    }
    /// Fetch BPM/key for current + next (cached per video id).
    func refreshAutoMixMeta() {
        for track in [current, queue.indices.contains(index + 1) ? queue[index + 1] : nil] {
            guard let vid = track?.videoId, autoMixMeta[vid] == nil,
                  !autoMixMetaWanted.contains(vid) else { continue }
            autoMixMetaWanted.insert(vid)
            if loudnessCache[vid] == nil {
                Task { @MainActor in
                    if let f = await API.shared.loudness(videoId: vid) {
                        self.loudnessCache[vid] = Float(max(0.25, min(3.0, f)))
                    }
                }
            }
            Task { @MainActor in
                if let meta = try? await API.shared.automixMeta(videoId: vid) {
                    self.autoMixMeta[vid] = meta
                } else {
                    // Bundle195: failed meta fetch retries next
                    // refresh (was wanted-forever, no retry).
                    self.autoMixMetaWanted.remove(vid)
                }
            }
        }
    }
    /// Fade length that actually runs: AutoMix plan when on,
    /// else the plain crossfade setting. Never more than half
    /// the track (SimpMusic: tracks under 20s do not crossfade).
    func effectiveFadeSeconds(audioEnd: Double) -> Double {
        // Bundle 184 crossfade verify: explicit Crossfade Off in
        // Settings was ignored while AutoMix was on (default), so
        // tracks still blended 15-45s. Off means off.
        // Bundle191: AutoMix is its own switch. Gating it on the
        // plain-crossfade setting meant AutoMix ON + Crossfade Off
        // (a normal Settings combo) silently never blended -- Excel:
        // "they are on but I don't see em doing anything".
        if autoMixOn {
            if audioEnd < 20 { return 0 }
            return min(autoMixFadeSeconds, audioEnd / 2)
        }
        return crossfadeSeconds
    }

    var normaliseOn: Bool {
        get { UserDefaults.standard.object(forKey: "themis.normalise") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "themis.normalise"); settingsVersion += 1 }
    }
    var lowDataOn: Bool {
        get { UserDefaults.standard.bool(forKey: "themis.lowData") }
        set {
            UserDefaults.standard.set(newValue, forKey: "themis.lowData"); settingsVersion += 1
            NotificationCenter.default.post(name: .themisLowDataChanged, object: nil)
        }
    }

    /// FlowMix: when a queue runs out, the next songs are picked to
    /// match the feel of what is playing (audio fingerprint + the
    /// listener's own session flow), instead of the regular radio.
    /// On by default (bundle191: Excel could not see it working);
    /// explicit Settings/player choice still wins.
    var flowMixOn: Bool {
        get { UserDefaults.standard.object(forKey: "themis.flowMix") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "themis.flowMix"); settingsVersion += 1 }
    }

    /// True once the player has run out of the user's queue and is
    /// auto-picking what plays next by flow. Cleared when the user
    /// manually starts a track or playlist.
    var isAutomixing = false
    /// The artist whose radio is driving the queue. Set when an artist
    /// shelf is tapped (This Is / radio / Sounds like / top mix / album):
    /// the queue then keeps topping up from that artist + similar artists
    /// + same-feel tracks, endlessly, instead of drifting back to random
    /// songs from history. Cleared by any other play.
    var radioArtist: String?
    /// A queue started by playSingle (one track + recommender top-up),
    /// as opposed to a user-chosen playlist/album. A radio queue re-seeds
    /// from every track: each song starts its own algorithm.
    private var isRadioQueue = false
    /// The track the current radio queue was seeded from. When a different
    /// track starts, the queue re-seeds from it and this moves to it.
    private var radioSeedId: String?
    /// Bumped on every explicit new play / context switch. A refill
    /// captures it at claim; if it changed while the fetch was in
    /// flight, the rows belong to the OLD context and are dropped
    /// (VIØXS refill landing after fakemink started, 2026-12-20).
    /// Natural track advance does not bump it: same-context refill
    /// stays valid.
    private var queueContextGeneration = 0

    /// Audio quality: 0 = Auto, 1 = High, 2 = Data saver. DEFAULT IS
    /// HIGH (build 87): unset used to read 0 = Auto, and Auto on mobile
    /// data silently picked the low itag 139 (~48 kbps AAC) -- that is
    /// why playback sounded dull on 3G. Auto/Data saver are now only
    /// ever an explicit Settings choice.
    var audioQuality: Int {
        get {
            if UserDefaults.standard.object(forKey: "themis.audioQuality") == nil { return 1 }
            return UserDefaults.standard.integer(forKey: "themis.audioQuality")
        }
        set {
            let old = UserDefaults.standard.integer(forKey: "themis.audioQuality")
            UserDefaults.standard.set(newValue, forKey: "themis.audioQuality"); settingsVersion += 1
            // (1.17dp) Turning Data saver off must start motion on the
            // track already playing, not only on the next one.
            if old != newValue {
                NotificationCenter.default.post(name: .themisDataSaverChanged, object: nil)
            }
        }
    }

    /// Audio visualizer (the mod's): the Now Playing background pulses
    /// with the bass, mids and highs. Off by default; a choice in
    /// Settings -> Playback, never forced on.
    var visualizerOn: Bool {
        get { UserDefaults.standard.bool(forKey: "themis.visualizer") }
        set { UserDefaults.standard.set(newValue, forKey: "themis.visualizer"); settingsVersion += 1 }
    }

    /// Accent follows the cover (the mod's): the player's accent colour
    /// comes from the current artwork instead of the fixed peach.
    /// Follow the cover's colours in the player background. ON by
    /// default (the artwork-led player); the user can turn it off in
    /// Settings. A plain bool(forKey:) reads false when the key was
    /// never set, so default to true until the user chooses.
    var followArtworkColors: Bool {
        get {
            if UserDefaults.standard.object(forKey: "themis.followArtworkColors") == nil { return true }
            return UserDefaults.standard.bool(forKey: "themis.followArtworkColors")
        }
        set { UserDefaults.standard.set(newValue, forKey: "themis.followArtworkColors"); settingsVersion += 1 }
    }

    /// Playback speed, 0.5-2x. Pitch is preserved (timeDomain), so a
    /// faster song does not chipmunk.
    var playbackRate: Double {
        get { UserDefaults.standard.object(forKey: "themis.playbackRate") as? Double ?? 1.0 }
        set { UserDefaults.standard.set(newValue, forKey: "themis.playbackRate") }
    }
    /// Bumped on every setPlaybackRate. playbackRate itself is a computed
    /// UserDefaults read, so @Observable never sees it change and the
    /// speed button's label never updated after a tap -- the view only
    /// re-renders when a stored property it read changes. The label
    /// reads this version (via .id) so it refreshes with the new rate.
    private(set) var playbackRateVersion = 0

    /// Apply a new speed now (and keep it for play()/resume(), which use
    /// defaultRate).
    func setPlaybackRate(_ rate: Double) {
        playbackRate = rate
        playbackRateVersion += 1
        player.defaultRate = Float(rate)
        if isPlaying { player.rate = Float(rate) }
    }
    /// True when the current quality choice means a low-bitrate stream.
    var isDataSaver: Bool {
        if audioQuality == 2 { return true }
        if audioQuality == 1 { return false }
        return Connectivity.shared.isExpensive
    }

    /// iOS system Low Data Mode (Settings -> Mobile Data -> Low Data
    /// Mode), from NWPath.isConstrained -- NOT the app's own manual
    /// lowDataOn toggle. When the system says the network is
    /// constrained, animated art must not load or play: the static
    /// cover shows instead. Read live (not cached) so flipping the
    /// system switch takes effect without an app restart.
    var systemLowData: Bool { Connectivity.shared.isConstrained }

    /// The three switches that can block animated art, as one
    /// combined state (1.17dr). Before this, the gates were checked
    /// in three separate places (loadAnimatedArtwork, bigAnimated,
    /// the player) and re-run from two separate observers -- and
    /// the app's own lowDataOn toggle had no observer at all, so
    /// flipping it mid-track did nothing until the next song. One
    /// object, one refresh.
    struct MotionGate {
        let systemLowData: Bool
        let appLowData: Bool
        let dataSaver: Bool
        /// iOS Low Power Mode (Excel Dec 26): no animated-art
        /// request, download, or server conversion trigger.
        /// Still cover only; cached files are not fetched either.
        let lowPower: Bool

        var blocked: Bool { systemLowData || appLowData || dataSaver || lowPower }

    }

    /// The three motion gates as one object (1.17dr).
    var motionGate: MotionGate {
        MotionGate(systemLowData: systemLowData, appLowData: lowDataOn, dataSaver: isDataSaver,
                   lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    /// One refresh for every gate change (1.17dr MotionGate): any of
    /// the three switches flipping re-runs the motion load for the
    /// track playing now. loadAnimatedArtwork re-checks the gates
    /// itself, so one call covers both directions (a gate turning
    /// on clears the animation, one turning off loads it).
    private func refreshMotionForGateChange() {
        motionToken += 1
        guard let current else { return }
        loadAnimatedArtwork(for: current)
    }

    /// The item now playing, for the visualizer tap to check it is
    /// still current before installing.
    var currentItem: AVPlayerItem? { player.currentItem }

    /// Durations the player measured from the real audio file, keyed by
    /// video id. Once a duration is learned it sticks: a replay never shows
    /// the catalogue's wrong value (0:01, or 5m for a 2m song) again.
    private static let learnedDurationsKey = "themis.learnedDurations.v3"
    /// Build 90: learned durations are DEAD. A length measured from
    /// the stream (a longer upload, trailing audio) was saved,
    /// promoted to "catalogue" on restore/crossfade, and reported
    /// back to the server -- Cross showed 4:06 against a 2:47
    /// catalogue and the poison loop kept it there. The catalogue
    /// is the only duration authority; the stream length is a
    /// display fallback for catalogue-less tracks and is never
    /// saved, promoted, or reported.
    func learnedDuration(for videoId: String) -> Double? { nil }
    func saveLearnedDuration(_ seconds: Double, for videoId: String) {}
    /// The duration to report to the server for the current track: the
    /// EFFECTIVE length the player displays, not the raw file length.
    /// A file can be longer than the song (Limerence: file 11:36, song
    /// 5:48); reporting the file's length made the server overwrite the
    /// correct catalogue value with it on the next play.
    private var currentLearnedDurationMs: Int? {
        // Only a real catalogue length is ever reported. Reporting
        // the stream/display length taught the server the inflated
        // value, which then came back as "catalogue" next play.
        catalogueDuration > 2 ? Int(catalogueDuration * 1000) : nil
    }

    /// (FIX 7) Adopt the server's length for a track that started from a
    /// cached row. One GET per track start (no cache is cleared, so
    /// Library stays fast); the queue row is rewritten so the corrected
    /// value is also what saveLastPlayed keeps on disk.
    private func refreshDurationFromServer(for track: Track) {
        let trackId = track.id
        let videoId = track.videoId
        Task { @MainActor [weak self] in
            // Catalogue is the only duration authority. Retry when the
            // fetch fails OR the server row still has no duration:
            // a missing catalogue must never fall back to the stream
            // length (extra duration), so this refresh is the only
            // way the clock gets a total.
            var fresh: Track?
            for attempt in 0..<3 {
                fresh = try? await API.shared.track(id: trackId)
                if let ms = fresh?.durationMs, ms > 2000 { break }
                if attempt < 2 {
                    try? await Task.sleep(for: .seconds(attempt == 0 ? 3 : 6))
                }
            }
            // Duration confirm: identity must match this song, or
            // the value is not adopted (wrong-row protection).
            guard let fresh, fresh.id == trackId || fresh.videoId == videoId,
                  let ms = fresh.durationMs, ms > 2000 else { return }
            print("[THEMIS-DURATION] confirmed id=\(trackId) cat=\(ms)")
            guard let self,
                  self.current?.id == trackId || self.current?.videoId == videoId
            else { return }
            // Adopt even when the queue row already carries this ms:
            // catalogueDuration can have been reset to 0 by a later
            // load/crossfade path, and the old `durationMs != ms`
            // guard then returned forever -- total stuck at 0:01
            // (White Ash, catalogue 69.9s, shown 0:01 at 0:55).
            // Patch every queue row of this song, not just current:
            // a duplicate row later in Up Next must not resurrect
            // the missing/stale duration when it starts.
            for i in self.queue.indices
            where self.queue[i].id == trackId || self.queue[i].videoId == videoId {
                self.queue[i] = self.queue[i].replacingDuration(ms)
            }
            let seconds = Double(ms) / 1000
            // Move the clock only while the playhead is still inside the
            // corrected length: a server value shorter than what already
            // played is wrong for this audio, and clamping to it would
            // end the song early.
            self.catalogueDuration = seconds
            self.duration = seconds
            if self.position > seconds { self.position = seconds }
        }
    }
    var muted: Bool {
        get { UserDefaults.standard.bool(forKey: "themis.muted") }
        set { UserDefaults.standard.set(newValue, forKey: "themis.muted") }
    }
    private var timeObserver: Any?
    /// Widget commands (AppIntent -> Keychain -> here). The nonce of
    /// the last command acted on, so a tap is never executed twice.
    private var lastWidgetCommandNonce: String?
    private var widgetCommandTimer: Timer?
    private var backgroundSaveObserver: NSObjectProtocol?
    private var constrainedObserver: NSObjectProtocol?
    private var dataSaverObserver: NSObjectProtocol?
    private var lowDataObserver: NSObjectProtocol?
    private var connectivityObserver: NSObjectProtocol?
    /// Playback gave up while offline (offline branch, mid-song
    /// retries exhausted, queue halted): resume by itself when
    /// connectivity returns, no Next/Previous tap needed.
    private var awaitingConnectivity = false
    private var itemEndObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?
    private var stallObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var mediaResetObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var artworkToken = 0
    private var motionToken = 0
    /// Build 200: cover-still has its OWN token. It used to ride
    /// motionToken, so a gate flip / animated reload cancelled
    /// the fullscreen still and left the square card.
    private var coverStillToken = 0
    private var tickCounter = 0
    private var retryCount = 0
    /// Tracks in a row that would not play. The second one in a row stops
    /// the queue instead of spinning through songs that will all fail the
    /// same way. Reset the moment a track really plays.
    private var consecutiveFailures = 0
    private var retryTrackId: String?
    /// Where to resume after a retry. An early end is a stream hiccup, not
    /// a finished song, so the retry picks up where it stopped (1s before,
    /// for a smooth overlap) instead of starting the song over.
    private var pendingResumeAt: Double?
    /// Stall detector: the last position that actually advanced, and when.
    private var lastAdvanceAt = Date()
    private var lastAdvancePosition = 0.0
    /// When the player has been waiting for data this long, it is stuck.
    private var stalledSince: Date?
    /// Mid-song stall recovery (1.17dh): a song that played fine and
    /// then died partway through must hold its position and retry
    /// until the audio is back — not be abandoned after one retry.
    /// `midSongRetryCount` is the attempts spent on THIS track since
    /// it was last really playing; `midSongStallPosition` is where
    /// the audio died; `midSongRetrying` means a retry is in flight
    /// or the song is being watched after one; `midSongBackoffPending`
    /// means a retry is queued (so the 12s detector cannot queue a
    /// second one for the same stall). A track gets at most
    /// `midSongMaxRetries` attempts, alternating the proxy and the
    /// direct URL, before the player stops on it with a message.
    private var midSongRetryCount = 0
    private var midSongStallPosition = 0.0
    private var midSongRetrying = false
    private var midSongBackoffPending = false
    private var midSongStallTask: Task<Void, Never>?
    private let midSongMaxRetries = 6

    /// The stall detector compares the clock with the last position that
    /// moved. That bookkeeping belongs to one song: carrying it over made a
    /// new song (position 0) look frozen against the old one's 200s, so ~10s
    /// into every following track it "stalled", reloaded the song (the 2s
    /// restart) and used up the single retry, so the next real hiccup skipped.
    private func resetStallClock() {
        lastAdvancePosition = 0
        lastAdvanceAt = Date()
        stalledSince = nil
    }
    private var loudnessToken = 0
    private var resumeAfterInterruption = false
    private var resumeRetries = 0
    /// Build 207: whether OUR session activation last succeeded.
    /// AVAudioSession has no isActive getter; without tracking it a
    /// player ticking on a deactivated/interrupted session looked
    /// "playing" while silent, and a play tap toggled it to pause
    /// instead of reactivating.
    private var sessionIsActive = false
    /// When primary (actually sounding) other audio was first seen
    /// during this interruption. Sustained primary with no live
    /// call = video / long-form other player (park, never resume
    /// over it); no primary at all = the other app merely opened
    /// (idle WhatsApp) and playback must carry on at once.
    private var interruptionPrimarySince: Date?
    /// Parked for sustained video/other-player audio: only a
    /// sustained-quiet confirm, interruption-ended, foreground
    /// return or an explicit tap brings music back -- never a
    /// gap between clips.
    private var videoParked = false
    private var parkedQuietSince: Date?
    private var lastAutoResumeAttemptAt: Date?
    /// Balanced audio ownership: every manual pause, explicit
    /// play/DJ/skip tap and new interruption bumps this. Async
    /// auto-resume / watchdog timers capture the generation they
    /// were scheduled under and die silently when it moves, so a
    /// stale timer can never resurrect playback after the
    /// listener paused, tapped play themselves, or another app
    /// took audio again.
    private var audioGeneration = 0
    /// When the listener last explicitly claimed audio (play /
    /// DJ / skip / widget resume). A resolve landing shortly
    /// after may take audio; a continuation landing long after,
    /// while another app is sounding, yields instead.
    private var lastExplicitAudioClaimAt: Date?
    /// One quiet-confirmation chain per generation at a time:
    /// foreground return fires both resumeIfInterrupted and
    /// ensureAudibleAfterOpen, and they must not stack timers.
    private var quietResumeGeneration: Int?
    private var quietResumeChainActive = false
    private var quietResumeChainToken = 0
    /// Bundle 187: one dead-item re-resolve per owed-resume epoch.
    private var resumeReloadTried = false
    private var ensureOpenScheduledGeneration: Int?
    /// Video/other-app takeover watch (Excel 2026-12-23: "I can't
    /// watch a video as long as a song is playing, I gotta press
    /// pause manually"). SimpMusic/Spotify pattern: the other app
    /// wins while it sounds. Bundle 186 (Excel Dec 27) reversed
    /// the stay-winning half: park, then auto-resume when it stops
    /// -- no tap. Two cases the
    /// interruption path alone missed:
    /// 1. Mixable video (TikTok/Instagram/Safari feed audio often
    ///    uses .mixWithOthers): no interruption ever arrives, so
    ///    THEMIS played straight over the video.
    /// 2. Nonmixable video: interruption began, but the bounded
    ///    quiet-resume watch reclaimed audio in a gap between
    ///    clips (double-quiet 1.2s), fighting the video app.
    /// Sustained other audio with no live call = intentional
    /// takeover: duck at once (video audible), then park after
    /// the streak with the resume still owed. A live CallKit
    /// call is exempt -- calls keep
    /// the resume-once-after behaviour.
    private var otherAudioStreakStart: Date?
    private var otherAudioDucked = false
    private var otherAudioTimer: Timer?
    private var silenceHintObserver: NSObjectProtocol?
    private let callObserver = CXCallObserver()
    private var hasLiveCall: Bool {
        callObserver.calls.contains { !$0.hasEnded }
    }
    /// True only when the listener pressed pause. A phone call, a video in
    /// another app or a route change must not count as "they wanted silence",
    /// or the music never comes back on its own.
    private var userStopped = false
    /// Single-owner arbitration (build 118): the listener's latest
    /// play/pause intent. Async work (a late resolve, a failure
    /// retry, a queue refill, a preview) must never override it --
    /// that override was the app fighting the listener for control:
    /// pause during a resolve and the song started anyway when the
    /// resolve landed. Explicit play/next/previous/resume set it;
    /// pause clears it; setCurrentItem honours it over its autoplay
    /// argument, so a late installer loads paused instead of playing.
    private var playbackIntent = false
    /// When the current cold load began; a play tap on a load
    /// wedged >8s force-recovers instead of cancelling intent.
    private var loadStartedAt: Date?
    private var userPlayedThisLaunch = false
    private var extending = false
    /// When the current refill started. A refill's awaits are bounded
    /// by the API session (30s request / 120s resource), so a fetch
    /// older than 150s is stale by definition -- a hung task must never
    /// freeze every later refill forever (1.17df).
    private var extendingSince: Date?
    /// True when a refill is in flight AND fresh. A stale one counts as free.
    private var isExtendingStale: Bool {
        guard extending, let since = extendingSince else { return false }
        return Date().timeIntervalSince(since) > 150
    }
    /// Guard so one track end advances the queue exactly once (web's
    /// _advancedFor). Without it the 0.25s clock and the end notification
    /// can both fire for the same ending and skip tracks into silence.
    private var advancingFor: String?
    /// Bundle 182: bounded tail-refill retry (end of queue, refill
    /// starved). Independent of the 0.25s tick, which stops firing
    /// once the player pauses at the end -- that is why a starved
    /// tail sat silent forever with a pause icon (Death in June,
    /// 3:37/3:37, Up next empty, Excel Dec 26).
    private var tailRetryTask: Task<Void, Never>?
    private var tailRetryCount = 0
    private var lastHorizonAttemptAt: Date?
    /// Track whose deferred cold-restore extras (animated art,
    /// lyrics) already started; resume() must not restart them
    /// on every pause/play.
    private var deferredExtrasTrackId: String?
    /// The track the user explicitly skipped FROM with Next/Previous.
    /// Set synchronously by next()/previous(); advanceAfterEnd's
    /// repeat-one branch refuses to replay it. See that branch.
    private var skippedTrackId: String?
    /// What the widget timeline was last reloaded for. WidgetKit gives
    /// ~40-70 reloads a day; calling reloadAllTimelines on every
    /// publishNowPlaying burned the budget in about an hour and iOS
    /// then froze the last snapshot. Only a real change reloads it.
    private var lastWidgetTrackId: String?
    private var lastWidgetIsPlaying = false
    // Build 103: reload discipline is build 83's again -- reload
    // ONLY on track change or play/pause flip (plus artwork
    // landing). Build 102 also reloaded on title/progress-jump/
    // duration-landing, burning the ~40-70/day WidgetKit budget
    // until iOS froze the widget on "Nothing playing". Steady
    // progress needs no reload: the widget's timer bar animates.
    /// Track id whose cover art was last uploaded to /nowplaying. The
    /// 2s tick reports position every time, but the ~239 KB base64
    /// cover is only (re-)sent when the track changes. (1.17do: the
    /// every-2s full-art upload was ~4.5 MB/min -- the 4.32 GB leak.)
    private var lastReportedArtworkTrackId: String?
    /// Track id `lastArtwork` belongs to. Art is only embedded in a
    /// /nowplaying report when this matches the reported track --
    /// otherwise the widget got the previous song's cover (or, after
    /// the loadCurrent reset, no cover at all and the send was still
    /// marked done, so it never arrived: widget artwork fallback).
    private var lastArtworkTrackId: String?
    /// Last static artwork, re-applied on every publish so a later publish
    /// can never lose the lock-screen cover.
    /// The MPMediaItemArtwork built ONCE per image (in didSet), reused by
    /// every publishNowPlaying instead of rebuilt on every now-playing
    /// update (the tick publishes every 2s). Rebuilding it each time
    /// re-registered the same image with the system over and over.
    private var lastArtwork: UIImage? {
        didSet {
            if let art = lastArtwork {
                lastArtworkItem = MPMediaItemArtwork(boundsSize: art.size) { _ in art }
            } else {
                lastArtworkItem = nil
            }
        }
    }
    private var lastArtworkItem: MPMediaItemArtwork?
    /// Day 1: a blank cover that replaces the previous track's art
    /// the moment the song changes. Removing the artwork key leaves
    /// iOS showing the cached old sleeve under the new title; setting
    /// a new (blank) artwork forces the refresh, and the real cover
    /// replaces it when loadArtwork finishes.
    private static let blankArtwork: MPMediaItemArtwork = {
        let size = CGSize(width: 1, height: 1)
        UIGraphicsBeginImageContextWithOptions(size, true, 1)
        UIColor.black.setFill()
        UIRectFill(CGRect(origin: .zero, size: size))
        let img = UIGraphicsGetImageFromCurrentImageContext() ?? UIImage()
        UIGraphicsEndImageContext()
        return MPMediaItemArtwork(boundsSize: size) { _ in img }
    }()
    /// The animated artwork objects for the current track, stored like
    /// lastArtworkItem and re-applied on every publishNowPlaying. The
    /// animated keys used to be set once, at the end of
    /// loadAnimatedArtwork, and every later publish rebuilt the dict
    /// from the getter: if the system does not hand the animated
    /// objects back, the tick publish (every 2s) silently dropped them
    /// within seconds of them being set, so the lock screen never
    /// animated while the in-app player -- which plays the HLS directly
    /// and never touches these keys -- worked fine. Stored as Any so
    /// the iOS 26-only type needs no availability on the property.
    private var lastAnimatedSquare: Any?
    private var lastAnimatedTall: Any?
    // Build 172 animated determinism (Excel Dec 24: same Tems album
    // card 20:31, fullscreen 20:44, card 20:44). Every track used to
    // clear both keys, refetch the payload, re-download/re-validate
    // the mp4s (concurrent same-key downloads deleted each other's
    // file), and swap in under a FRESH artworkID -- so whether the
    // lock screen animated was a race outcome per track. Now: the
    // album's known animated objects are kept and re-installed at
    // once for the next track on the album, swaps are upgrade-only
    // per shape (still=1 < real=2, never a downgrade once a real
    // cover is known for the album), and the artworkID is stable
    // per animated asset (album key + shape + asset URL hash), not
    // per track or per set.
    private var animatedAlbumKey: String?
    private var animatedSquareRank = 0
    private var animatedTallRank = 0
    /// Lane D: the now-playing session was ended on purpose
    /// (queue ended with no refill, no song, sign-out) and the
    /// animated-art lockscreen wallpaper cleared with it.
    /// While set and playback is not intended, publishNowPlaying
    /// and the direct artwork writes must NOT resurrect the
    /// session -- a tick/artwork landing after the clear used
    /// to re-apply the ended song's animated art, so the
    /// wallpaper persisted with no song playing. A load or an
    /// explicit play (playbackIntent) clears it and the stored
    /// art re-applies at once. Pause never sets it: paused
    /// lockscreen stays fullscreen (build200, Excel).
    private var nowPlayingSessionCleared = false
    private struct KnownAnimated {
        var square: Any?
        var tall: Any?
        var squareRank = 0
        var tallRank = 0
        var preview: UIImage?
    }
    private var knownAnimated: [String: KnownAnimated] = [:]

    /// Normalised album identity for animated art: primary artist +
    /// album, case/diacritic/punctuation folded, so "Tems" and
    /// "Tems, ..."-style per-track artist strings on one album map
    /// to ONE animated asset instead of one race per spelling.
    /// No album: the track itself (art is not shared then).
    nonisolated static func animatedAlbumKey(for track: Track) -> String {
        func fold(_ s: String) -> String {
            let lowered = s.folding(options: [.diacriticInsensitive, .caseInsensitive],
                                    locale: nil).lowercased()
            let cleaned = lowered.map { $0.isLetter || $0.isNumber ? $0 : " " }
            return String(cleaned).split(separator: " ").joined(separator: " ")
        }
        let album = fold(track.album ?? "")
        guard !album.isEmpty else { return "track|\(track.videoId ?? track.id)" }
        var artist = track.artist
        for sep in [" feat.", " feat ", " ft.", " ft ", " featuring ", ",", "&"] {
            if let r = artist.range(of: sep, options: .caseInsensitive) {
                artist = String(artist[..<r.lowerBound])
            }
        }
        return "album|\(fold(artist))|\(album)"
    }

    /// Stable artworkID per animated asset (build 172). The build-169
    /// fresh-ID-per-set escaped a legacy still/failure cached under
    /// the plain album key, but a new ID on every track made the
    /// system re-request (and sometimes fail) the same video over
    /// and over. This namespace is new (no legacy poison under it)
    /// and the ID only changes when the asset URL itself changes.
    nonisolated static func stableArtworkID(key: String, shape: String, asset: URL) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in asset.absoluteString.utf8 {
            hash ^= UInt64(byte); hash = hash &* 0x100000001b3
        }
        return "anim172|\(key)|\(shape)|\(String(hash, radix: 16))"
    }

    // Build 172 cold-start deadline owner + end watchdog state.
    // One generation per loadCurrent: every async loser (resolve,
    // watch, recover) captures it and dies when it moves, instead
    // of racing the winner and installing paused/stale (the 90s
    // pause+play-instant symptom, themis-cold-start REPORT).
    private var loadGeneration = 0
    /// Bundle 185 switch fix: which track's item is actually
    /// installed on `player`. UI current != installed during a
    /// resolve; guards must compare this, never bare playing
    /// state (old audio resumed under a new title discarded
    /// the new track's resolve -- DeMarco/Otherside Dec 26).
    private var installedTrackId: String?
    private var coldOwnerTask: Task<Void, Never>?
    private var coldResolveTask: Task<Void, Never>?
    /// Bundle 184: true only while a phone-first resolve for the
    /// current track is actually in flight (coldResolveTask stays
    /// non-nil after completion, so it cannot prove that).
    private var coldResolveInFlight = false
    private var coldWatchTask: Task<Void, Never>?
    private var coldRecoverTask: Task<Void, Never>?
    private var coldDeadlineAt: Date?
    private var coldTrackId: String?
    private var coldRecoveredGeneration = -1
    private var coldDiagGeneration = -1
    private var otherAudioSoundingAtClaim = false
    private var endWatchdogTimer: Timer?
    private var endFrozenSince: Date?
    private var endFrozenPosition = -1.0
    private var endFrozenTrackId: String?
    /// Next-track prefetch, once per track (web prefetches at dur-30).
    private var prefetchedFor: String?
    /// Direct URLs resolved ahead of time, keyed by video id, so the next
    /// track starts at once instead of paying an on-device resolve gap.
    private var prefetchedURLs: [String: (url: URL, headers: [String: String])] = [:]
    /// The videoId whose AVPlayerItem is already sitting on the idle
    /// player, buffering, from the dur-30 warm-up. beginCrossfade uses
    /// it when it matches the next track instead of building a fresh
    /// item with no buffer.
    private var prebufferedVid: String?
    /// A volume the listener set by hand; the server loudness gain must not
    /// overwrite it mid-song.
    private var manualVolume: Float?
    /// The mini player can ask the full player to open with lyrics or the
    /// queue already showing, like the web bar's pills do.
    var presentLyrics = false
    var presentQueue = false

    /// Sleep timer, the same one the web player has: either a countdown that
    /// fades out, or "at the end of this track".
    private(set) var sleepUntil: Date?
    private(set) var sleepAtTrackEnd = false
    private var sleepTask: Task<Void, Never>?

    private(set) var queue: [Track] = []

    // DJ queue restore (Excel 2026-12-21: "When dj is stopped,
    // does my queue go back to normal?" -- it did not: DJ Switch
    // replaced the whole queue with a mood queue and the old
    // queue was lost). Snapshot on DJ entry; only a DJ replace
    // (feed start / Switch mood queue) arms the restore. Closing
    // DJ keeps the playing song and puts the pre-DJ upcoming
    // back behind it, so Next is the normal queue again.
    private var preDJQueue: [Track]?
    private var preDJIndex = 0
    private var preDJUserQueuedIds: Set<String> = []
    private var preDJRadioArtist: String?
    private var preDJIsRadioQueue = false
    private var preDJRadioSeedId: String?
    private var djReplacedQueue = false

    func snapshotQueueForDJ() {
        guard preDJQueue == nil else { return }
        preDJQueue = queue
        preDJIndex = index
        preDJUserQueuedIds = userQueuedIds
        preDJRadioArtist = radioArtist
        preDJIsRadioQueue = isRadioQueue
        preDJRadioSeedId = radioSeedId
        djReplacedQueue = false
    }

    func markDJReplacedQueue() {
        if preDJQueue != nil { djReplacedQueue = true }
    }

    /// DJ session ended by an explicit play elsewhere (Excel
    /// 2026-12-23): the user's pick replaces the queue, so the
    /// pre-DJ snapshot must be dropped, NOT restored over their
    /// pick later (DJ close / onDisappear restore is then a
    /// no-op). Distinct from restoreQueueAfterDJ (DJ close keeps
    /// the playing song + normal upcoming).
    func clearDJQueueSnapshot() {
        preDJQueue = nil
        djReplacedQueue = false
        preDJUserQueuedIds = []
        preDJRadioArtist = nil
        preDJIsRadioQueue = false
        preDJRadioSeedId = nil
    }

    /// Idempotent: close pill and onDisappear both call this.
    /// No DJ replace = queue never left normal, nothing to do.
    func restoreQueueAfterDJ() {
        guard let saved = preDJQueue else { return }
        let replaced = djReplacedQueue
        preDJQueue = nil
        djReplacedQueue = false
        guard replaced, !saved.isEmpty else { return }
        let upcoming = saved.dropFirst(min(preDJIndex + 1, saved.count))
            .filter { $0.id != current?.id }
        if let cur = current {
            queue = [cur] + upcoming
            index = 0
        } else {
            queue = saved
            index = min(preDJIndex, saved.count - 1)
        }
        userQueuedIds = preDJUserQueuedIds
            .intersection(Set(queue.map(\.id)))
        radioArtist = preDJRadioArtist
        isRadioQueue = preDJIsRadioQueue
        radioSeedId = preDJRadioSeedId
        // Any refill still fetching for the DJ queue is stale.
        queueContextGeneration += 1
        isShuffled = false
        originalQueue = []
        publishNowPlaying(reloadWidget: true)
    }
    /// Tracks the user explicitly queued (Add to queue / Play next).
    /// The radio reseed (reseedRadio) rebuilds everything after the
    /// current track from the new song's algorithm, and without this
    /// it wiped those picks the moment the next track started -- the
    /// song sat in Up Next until the current track ended, then was
    /// gone. Kept picks survive a reseed, ahead of the fresh radio.
    private var userQueuedIds: Set<String> = []
    private(set) var index = 0
    private(set) var isPlaying = false
    private(set) var isLoading = false
    /// Build 166 (Excel): transport buttons always show play or
    /// pause -- never the wave-bars loading animation. Pause
    /// while audio plays OR playback is intended (resolving /
    /// buffering counts: tapping then pauses, per toggle());
    /// play when paused, yielded, or held on an error ("tap
    /// play to try again" must show a play glyph).
    var showsPauseIcon: Bool {
        isPlaying || (playbackIntent && !userStopped && lastError == nil)
    }

    /// Track ids of the last list the user explicitly picked
    /// (artist / playlist / album / shelf Play or Shuffle), in
    /// picked order. Radio refill appends to `queue` but never
    /// touches this, so a page can tell whether ITS list is the
    /// one playing now (build 167, Excel: artist-page play button
    /// never switched to pause).
    private(set) var explicitQueueIds: [String] = []

    /// True when the track playing now came from this page's
    /// list: either the picked list is exactly this list (order
    /// does not matter -- Shuffle picks the same set), or the
    /// current track is by this page's artist. The second arm
    /// covers artist-page rows / release pages, whose lists are
    /// subsets of the artist's tracks.
    func contextIsActive(tracks: [Track], artist: String? = nil) -> Bool {
        guard let cur = current else { return false }
        if let artist, !artist.isEmpty,
           cur.displayArtist.lowercased() == artist.themisArtist.lowercased() {
            return true
        }
        let ids = tracks.filter(\.isPlayable).map(\.id)
        return ids.contains(cur.id) && Set(explicitQueueIds) == Set(ids)
    }

    /// A page Play button shows pause only while its own list is
    /// the one playing (or buffering with intent, like the
    /// transport buttons). Another list playing keeps the play
    /// glyph: tapping it starts this list, it does not pause
    /// someone else's song.
    func contextShowsPause(tracks: [Track], artist: String? = nil) -> Bool {
        contextIsActive(tracks: tracks, artist: artist) && showsPauseIcon
    }

    /// CI screenshot seed only (-THEMIS_SEED_MINIPLAYER_LOADING,
    /// set by the UI test, never in normal use): a track stuck
    /// in the loading/buffering state with playback intended,
    /// so the shot proves the miniplayer transport shows the
    /// pause icon there -- not the removed wave-bars loader.
    /// No audio, no resolve, no timers.
    func seedLoadingMiniplayerForScreenshot() {
        queue = [Track(id: "seed-miniplayer-loading",
                       videoId: "seed-miniplayer-loading",
                       title: "Loading state (seed)",
                       artist: "Seed proof", durationMs: 214_000)]
        index = 0
        position = 42
        duration = 214
        isPlaying = false
        isLoading = true
        playbackIntent = true
        userStopped = false
        lastError = nil
    }
    private(set) var lastError: String?

    /// Day 0: one completion event per play session. The id of the
    /// track whose full_listen/skip was already reported, so a track
    /// that ends twice (end observer + crossfade + safety net) does
    /// not report twice and poison completion_ratio.
    private var completionReportedFor: String?
    // Session habits (this session only): skipped songs/artists are
    // suppressed in refill, liked/full-listened artists boosted.
    private var sessionSkippedKeys: Set<String> = []
    private var sessionSkippedArtists: [String: Int] = [:]
    private var sessionPositiveArtists: [String: Int] = [:]

    // 12 recent-7d / 13 fatigue: local play timestamps (song key +
    // "artist:<name>"), pruned to 7 days. Server last_played_at /
    // play_count, when sent, are honoured in enqueueNext too.
    private static let recent7dKey = "themis.recent7d.v1"
    private func recent7d() -> [String: [Double]] {
        let raw = (UserDefaults.standard.dictionary(forKey: Self.recent7dKey)
            as? [String: [Double]]) ?? [:]
        let cutoff = Date().timeIntervalSince1970 - 7 * 24 * 3600
        return raw.mapValues { $0.filter { $0 >= cutoff } }
            .filter { !$0.value.isEmpty }
    }
    private func recordRecent7d(_ t: Track) {
        var store = recent7d()
        let now = Date().timeIntervalSince1970
        let song = "\(t.title) \(t.artist)".lowercased()
            .filter { $0.isLetter || $0.isNumber }
        store[song, default: []].append(now)
        store["artist:\(t.displayArtist.lowercased())", default: []].append(now)
        // Bound the store: newest 400 keys only.
        if store.count > 400 {
            let keep = store.sorted { ($0.value.max() ?? 0) > ($1.value.max() ?? 0) }
                .prefix(400)
            store = Dictionary(uniqueKeysWithValues: Array(keep))
        }
        UserDefaults.standard.set(store, forKey: Self.recent7dKey)
    }
    private var lastHorizonRefillAt: Date?
    var upcomingCount: Int { max(0, queue.count - index - 1) }

    /// Bundle 182 memory shed (background / memory warning).
    /// Drops: decoded cover cache (disk copies stay), known
    /// animated previews for every album but the current one,
    /// prefetched URLs except the next track's, and stops the
    /// 20Hz visualizer timer (it published @Published bands
    /// forever, background included, once first started).
    /// Never touches queue, position, item, or intent: shedding
    /// must not change what is playing or what plays next.
    func shedMemory(keepCurrentArt: Bool) {
        ImageStore.shared.shed()
        AudioVisualizer.shared.stopTimer()
        if let key = animatedAlbumKey, keepCurrentArt {
            knownAnimated = knownAnimated.filter { $0.key == key }
        } else {
            knownAnimated = [:]
        }
        let nextVid = queue.indices.contains(index + 1)
            ? queue[index + 1].videoId : nil
        prefetchedURLs = prefetchedURLs.filter { $0.key == nextVid }
    }

    /// Day 0: report how one play session ended, once.
    /// - full_listen: played to the end, or past ~85% of the track.
    /// - skip: advanced away early (before 30s, or before half).
    /// - source: who advanced it — "user" (Next/Previous/tap),
    ///   "natural_end" (played out), "auto_after_failure" (the player
    ///   moved on because the track could not play; never a user skip).
    private func reportCompletion(source: String) {
        guard let t = current else { return }
        guard completionReportedFor != t.id else { return }
        completionReportedFor = t.id
        recordRecent7d(t)
        // Classification only: with no catalogue duration the item's
        // own length says whether this was a full listen. It is
        // never displayed, saved, or reported as the duration.
        let itemLimit = player.currentItem?.duration.seconds ?? 0
        let limit = catalogueDuration > 2 ? catalogueDuration
            : (itemLimit.isFinite && itemLimit > 2 ? itemLimit : duration)
        let ms = Int(position * 1000)
        if limit > 0, position >= limit * 0.85 {
            API.shared.markFullListen(t, msPlayed: ms, learnedDurationMs: currentLearnedDurationMs)
            print("[THEMIS-PLAY] full_listen track=\(t.id) video=\(t.videoId ?? "-") ms=\(ms) source=\(source)")
            // Full listen = strong taste signal: top the queue tail
            // up, seeded from the track that just finished (still
            // current here). Append-only via enqueueNext.
            sessionPositiveArtists[t.displayArtist.lowercased(), default: 0] += 1
            if let vid = t.videoId {
                topUpRadio(seed: vid, seedTrack: t, allowBeyondHorizon: true)
            }
        } else if position < 30 || (limit > 0 && position < limit * 0.5) {
            if source == "user" {
                // Session habit: this song/artist is negative now.
                let raw = "\(t.title) \(t.artist)".lowercased()
                sessionSkippedKeys.insert(raw.filter { $0.isLetter || $0.isNumber })
                sessionSkippedArtists[t.displayArtist.lowercased(), default: 0] += 1
            }
            API.shared.markSkipped(t, msPlayed: ms, source: source, learnedDurationMs: currentLearnedDurationMs)
            print("[THEMIS-PLAY] skip track=\(t.id) video=\(t.videoId ?? "-") ms=\(ms) source=\(source)")
        } else {
            // Mid-track advance: a plain play already covers it.
            print("[THEMIS-PLAY] partial track=\(t.id) video=\(t.videoId ?? "-") ms=\(ms) source=\(source)")
        }
    }

    /// Day 0: one structured line per failed resolve attempt, so a
    /// dead track can be diagnosed from the log alone — which track,
    /// which stage, and what the error was.
    private func logResolveFailure(videoId: String, stage: String, error: String) {
        print("[THEMIS-RESOLVE] FAIL video=\(videoId) stage=\(stage) error=\(error)")
    }
    /// Set when a track cannot play at all (no direct URL and no proxy):
    /// the full player shows a "sign in with YouTube" prompt. Cleared
    /// the moment a new item is installed.
    var youTubeSignInSuggested = false
    /// Bumped when a failure raises the suggestion, so the full player
    /// shows the prompt once per failure episode instead of on every
    /// retry (FIX 8).
    var youTubePromptEpisode = 0
    var position: Double = 0
    var duration: Double = 0
    /// Catalogue length (track.durationMs). The file/stream can be longer than the song
    /// (different upload, trailing silence) — the clock, scrubber and end-of-track must never run past this.
    private var catalogueDuration: Double = 0
    private var loudnessFactor: Float = 1
    private var loudnessCache: [String: Float] = [:]
    private var fadeTask: Task<Void, Never>?
    var isShuffled = false
    enum RepeatMode { case off, all, one }
    var repeatMode: RepeatMode = .off
    private var originalQueue: [Track] = []

    var current: Track? { queue.indices.contains(index) ? queue[index] : nil }
    var hasTrack: Bool { current != nil }
    /// Confirmed audio playback: the player is actually rendering
    /// sound right now — rate above zero, timeControlStatus .playing,
    /// and the item ready. timeControlStatus alone is not enough: a
    /// stalled or failed item can sit in a "playing" state while
    /// nothing comes out, and the lock screen already gates its rate
    /// on this same condition (see publishNowPlaying). The progress
    /// bar and the play/pause state follow this, never the bare flag.
    private var isConfirmedPlaying: Bool {
        player.rate > 0 && player.timeControlStatus == .playing
            && player.currentItem?.status == .readyToPlay
    }
    /// Total shown everywhere (player, mini, lockscreen): never past
    /// the catalogue length, even before the tick caps `duration`
    /// (paused/restored tracks showed the inflated cached total).
    var displayDuration: Double {
        // Hard cap everywhere this is read (full player, mini,
        // lock screen via publishNowPlaying): never past the
        // catalogue length, whatever the stream claims.
        catalogueDuration > 2 ? catalogueDuration : 0
    }
    var progress: Double {
        guard displayDuration > 1 else { return 0 }
        return min(1, max(0, position / displayDuration))
    }

    private init() {
        MainThreadWatchdog.start()
        // (90 Pc Nugget) One-time clear of remembered winning uploads: a
        // wrong-length upload could win once (primary dead during a wave)
        // and then stick forever, so the app kept playing a 3:21 copy for
        // a 16:44 song. Duration-gated alternates (below) stop it winning
        // again; clearing once drops any wrong entry already remembered.
        if !UserDefaults.standard.bool(forKey: "themis.winningUploadsClearedV1") {
            UserDefaults.standard.removeObject(forKey: "themis.winningUploads")
            UserDefaults.standard.set(true, forKey: "themis.winningUploadsClearedV1")
        }
        // (build 62) V2 clear: wrong-length winners could re-win AFTER
        // the V1 clear (the server duplicates path had no duration gate,
        // so a 3:21 copy re-won for the 16:44 Nugget). The server gate
        // stops it winning again; clearing once drops any wrong entry
        // already remembered.
        // (build 86) Purge cached durations once: learned/saved lengths
        // from wrong uploads inflated totals (Safe In Your Skin showed
        // 5:10). Catalogue is the authority; caches re-learn clean.
        if !UserDefaults.standard.bool(forKey: "themis.durationsPurgedV4") {
            // Build 90: purge learned lengths for good (Cross 4:06
            // vs catalogue 2:47). Nothing re-learns them now.
            UserDefaults.standard.removeObject(forKey: "themis.learnedDurations.v2")
            UserDefaults.standard.removeObject(forKey: "themis.learnedDurations.v3")
            UserDefaults.standard.set(true, forKey: "themis.durationsPurgedV3")
            UserDefaults.standard.set(true, forKey: "themis.durationsPurgedV4")
        }
        if !UserDefaults.standard.bool(forKey: "themis.winningUploadsClearedV2") {
            UserDefaults.standard.removeObject(forKey: "themis.winningUploads")
            UserDefaults.standard.set(true, forKey: "themis.winningUploadsClearedV2")
        }
        // Starting at once beats waiting for the buffer to look comfortable:
        // the server streams the file while it downloads, and a stall is
        // handled below rather than paid for up front on every track.
        // Bundle191: build185 exact (Excel override Dec 28).
        // False = start on first playable buffer; stall handling
        // below covers a thin buffer.
        player.automaticallyWaitsToMinimizeStalling = false
        // Opening THEMIS alone must not steal audio: activating a
        // nonmixable .playback session interrupts whatever is
        // sounding, even before anything here plays. Configure
        // the category always; only activate when nothing else
        // is sounding. An explicit play tap activates regardless.
        if anyOtherAudioIsSounding {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
        } else {
            activateSession()
        }
        registerRemoteCommands()
        observeSessionEvents()
        // NO checkWidgetCommands() here (1.17de): a command left in the
        // Keychain from a previous session (widget tapped while the app
        // was suspended/killed) used to fire on next launch, when
        // `current` was nil, so toggleOrResumeLast() fell through to
        // restoreLastPlayed(autoplay: true) -- the app auto-played on
        // open. The 0.5s timer below still drains commands while the
        // app is alive, scenePhase.active drains one the moment the
        // app wakes, and checkWidgetCommands() itself now ignores
        // commands older than ~60s. Launch only ever restores PAUSED.
        restoreLastPlayed()
        // Persist the last played song when the app backgrounds, so a
        // force-quit or a background kill never loses it: the tick saves
        // are the freshness, this is the guarantee.
        backgroundSaveObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.saveLastPlayed()
            UserDefaults.standard.synchronize()
            // Bundle 182: shed decoded art + visualizer before iOS
            // decides for us. Background audio keeps the process
            // alive, so footprint at backgrounding is what gets
            // the app killed while music plays (Excel Dec 26).
            self?.shedMemory(keepCurrentArt: true)
        }
        // Bundle 182: there was NO memory-warning handler anywhere
        // in the app. First warning now drops every cache that can
        // be rebuilt from disk/network; playback state is untouched.
        _ = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            PlaybackDiag.bump("memory-warning-shed")
            self?.shedMemory(keepCurrentArt: false)
        }
        _ = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, self.isPlaying || self.playbackIntent else { return }
            AudioVisualizer.shared.startTimer()
        }
        // Build 172: terminate save too (force-close from the app
        // switcher while backgrounded posts willTerminate when the
        // system gives notice; the 1s periodic save covers the
        // no-notice kill).
        _ = NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.saveLastPlayed()
            UserDefaults.standard.synchronize()
        }
        // Widget AppIntents write commands into the shared Keychain;
        // poll them so the widget toggles in place without opening
        // the app. Fires while the app is alive (foreground, or
        // background with audio); a suspended app picks the command
        // up when it wakes.
        widgetCommandTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkWidgetCommands() }
        }
        // Any motion gate flipping while the app is alive (1.17dr
        // MotionGate): one refresh re-runs the motion load for the
        // track playing now. loadAnimatedArtwork re-checks the gates
        // itself, so one call covers both directions (a gate turning
        // on clears the animation, one turning off loads it). The
        // system switch posts
        // .themisLowDataModeChanged, the app toggle posts
        // .themisLowDataChanged, Data saver posts
        // .themisDataSaverChanged.
        constrainedObserver = NotificationCenter.default.addObserver(
            forName: .themisLowDataModeChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshMotionForGateChange() }
        }
        // Low Power Mode flipping mid-track: same refresh; gate
        // turning on clears to still, turning off may load motion.
        NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshMotionForGateChange() }
        }
        // Data saver and the app's own Low Data toggle flipping
        // while the app is alive: the same single refresh as the
        // system switch above (1.17dr MotionGate). The app toggle had
        // no observer at all before this -- flipping it did nothing
        // until the next song.
        dataSaverObserver = NotificationCenter.default.addObserver(
            forName: .themisDataSaverChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                // A prefetched/cached URL may be the low rendition from
                // before the switch; never serve it after quality rises.
                self?.prefetchedURLs.removeAll()
                self?.cachedPlayURL = nil
                self?.cachedPlayVideoId = nil
                self?.refreshMotionForGateChange()
            }
        }
        lowDataObserver = NotificationCenter.default.addObserver(
            forName: .themisLowDataChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshMotionForGateChange() }
        }
        _ = Connectivity.shared // start the path monitor now, not on first Library visit
        connectivityObserver = NotificationCenter.default.addObserver(
            forName: .themisConnectivityRestored, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.resumeAfterConnectivityRestored() }
        }
        itemEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
        ) { [weak self] note in
            // Capture which track ended NOW, synchronously: if the user
            // taps Next before the Task below runs, `current` is already
            // the next song, and a repeat-one replay would restart the
            // wrong track. That is the bug: with repeat-one on, tapping
            // Next replayed the repeated song until repeat was turned off.
            let endedId = self?.current?.id
            Task { @MainActor in
                guard let self,
                      let item = note.object as? AVPlayerItem,
                      item === self.player.currentItem else { return }
                // The stream ended. The catalogue duration is NULL
                // for most tracks and wrong for duplicates, so it
                // cannot say whether the song was cut short. The
                // audio itself can: its own duration, when known,
                // is the ground truth. Only retry when the audio
                // ended well before its own (or the catalogue's)
                // length; otherwise the song is done, move on.
                // Retrying a finished song is what made it replay
                // and then skip to the next track.
                let itemDur = self.player.currentItem?.duration.seconds ?? 0
                let endAt: Double
                if itemDur.isFinite, itemDur > 5 {
                    endAt = itemDur
                } else if self.catalogueDuration > 5 {
                    endAt = self.catalogueDuration
                } else {
                    endAt = 0
                }
                if endAt == 0 {
                    // No length is known at all: the file never really
                    // loaded, so this "end" is a failed load, not a
                    // finished song. Route it through handleFailure
                    // (retry + circuit breaker) instead of advancing
                    // straight to the next track.
                    self.handleFailure(nil)
                    return
                }
                // Only a song that ended very early is a cut-short
                // stream worth retrying. The catalogue duration is wrong
                // for many tracks, so a finished song often sits well
                // under 70% of it — and retrying a finished song is what
                // made it replay and then skip to the next track.
                if endAt > 30, self.position < endAt * 0.3 {
                    self.handleFailure(nil)
                    return
                }
                // Bundle201 (Excel: songs cut past 1min): the
                // stream ended at its own short length while
                // the catalogue says the song runs much longer
                // -- a truncated/preview stream, not a finished
                // song. Trust the catalogue: retry the SAME
                // track at the cut position (bounded; the even
                // attempt takes the direct URL) before any skip.
                // After 3 cut-short retries, advance as before,
                // so a wrong-long catalogue row cannot wedge
                // the queue.
                if self.catalogueDuration > 60,
                   self.position > 30,
                   itemDur.isFinite, itemDur > 5,
                   itemDur < self.catalogueDuration - 30,
                   self.position < self.catalogueDuration - 30,
                   !self.userStopped {
                    if self.midSongRetryCount < 3 {
                        PlaybackDiag.note("cut-short end itemDur=\(itemDur) catalogue=\(self.catalogueDuration) pos=\(self.position): retry same track")
                        self.retryMidSongStall()
                        return
                    }
                }
                self.advanceAfterEnd(endedTrackId: endedId)
            }
        }
        failureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: nil, queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                guard let self,
                      let item = note.object as? AVPlayerItem,
                      item === self.player.currentItem else { return }
                self.handleFailure(item.error)
            }
        }
        stallObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.isLoading = true
            }
        }
    }

    // MARK: - Session events

    /// A phone call, a headphone unplug or a route change all have to leave the
    /// app in a state the lock screen agrees with; otherwise the phone shows
    /// "playing" while nothing comes out.
    private func observeSessionEvents() {
        // A media-services reset (a crash in the audio daemon, a Bluetooth
        // stack restart) deactivates everyone's session without an
        // interruption notification. Without this the app went quiet for good.
        mediaResetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // A reset deactivates everyone. Only come back if
                // playback was actually intended, and only after
                // other audio is confirmed quiet -- another app
                // may restart its audio first, and reactivating
                // blindly here was one of the fights. A paused
                // app claims nothing on a reset.
                let generation = self.bumpAudioGeneration()
                if (self.resumeAfterInterruption || self.isPlaying || self.playbackIntent),
                   !self.userStopped, self.hasTrack {
                    self.resumeAfterInterruption = true
                    self.resumeRetries = 0
                    self.cancelCrossfade()
                    self.player.pause()
                    self.idlePlayer.pause()
                    self.isPlaying = false
                    self.publishNowPlaying(reloadWidget: true)
                    self.scheduleQuietResume(generation: generation,
                                             delays: [0.6, 3.0, 8.0])
                }
            }
        }
        // Video takeover watch: hint notification for an instant
        // first check, 0.5s timer for the sustained streak (the
        // hint alone also fires for calls, so it never yields by
        // itself -- checkOtherAudioTakeover classifies).
        silenceHintObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.silenceSecondaryAudioHintNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.checkOtherAudioTakeover() }
        }
        if otherAudioTimer == nil {
            otherAudioTimer = Timer.scheduledTimer(
                withTimeInterval: 0.5, repeats: true
            ) { [weak self] _ in
                Task { @MainActor in self?.checkOtherAudioTakeover() }
            }
        }
        // Build 172 end watchdog: independent of the periodic time
        // observer, which stops firing when the playhead freezes at
        // the end (rate dropped / waiting item) -- exactly the
        // intermittent stuck-at-end case. 1s poll, position-based.
        if endWatchdogTimer == nil {
            endWatchdogTimer = Timer.scheduledTimer(
                withTimeInterval: 1.0, repeats: true
            ) { [weak self] _ in
                Task { @MainActor in self?.checkEndWatchdog() }
            }
        }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                guard let self,
                      let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                if type == .began {
                    // New epoch: timers from any earlier epoch die.
                    let generation = self.bumpAudioGeneration()
                    self.sessionIsActive = false
                    self.videoParked = false
                    self.parkedQuietSince = nil
                    // Build 207: do NOT stamp a takeover streak
                    // here. Merely opening WhatsApp activates its
                    // session and interrupts us while playing
                    // nothing; the old streak parked us 2.5s later
                    // on isOtherAudioPlaying alone (an idle session
                    // counts) and music only returned on opening
                    // THEMIS. Classification is by PRIMARY audio
                    // actually sounding (see checkOtherAudioTakeover):
                    // none = idle app, resume at once; sustained =
                    // video, park; live call = wait for ended.
                    self.otherAudioStreakStart = nil
                    self.interruptionPrimarySince =
                        self.primaryOtherAudioIsSounding ? Date() : nil
                    self.resumeRetries = 0
                    // Remember the intent before pausing. Buffering
                    // counts: build156 honest state keeps isPlaying
                    // false until audio really plays, so an
                    // interruption during launch-autoplay buffering
                    // used to record no intent and never resume.
                    self.resumeAfterInterruption = (self.isPlaying || self.playbackIntent) && !self.userStopped
                    // A crossfade's incoming player is not `player`
                    // yet: pausing only the outgoing left the
                    // incoming sounding over the call/other app and
                    // the fade then swapped it in as "playing".
                    self.cancelCrossfade()
                    self.player.pause()
                    self.idlePlayer.pause()
                    self.isPlaying = false
                    self.publishNowPlaying(reloadWidget: true)
                    // WhatsApp merely opening activates its session
                    // and interrupts us, then often never sends
                    // `.ended` while it sits in the foreground
                    // playing nothing. Build 207: probe fast and
                    // judge by primary audio only -- idle app (no
                    // primary, no call) resumes in under a second;
                    // a voice note/call/video actually sounding
                    // keeps every probe waiting, and sustained
                    // primary reclassifies to the video park.
                    if self.resumeAfterInterruption {
                        self.scheduleQuietResume(generation: generation,
                                                 delays: [0.35, 1.2, 3.0, 7.0, 15.0, 30.0])
                    }
                } else {
                    // Only resume when the interruption began while
                    // music was playing/intended. One that began
                    // while paused, or that the listener already
                    // answered with pause/play, starts nothing.
                    guard self.resumeAfterInterruption, !self.userStopped else { return }
                    self.otherAudioStreakStart = nil
                    self.interruptionPrimarySince = nil
                    self.videoParked = false
                    self.parkedQuietSince = nil
                    let generation = self.bumpAudioGeneration()
                    self.resumeRetries = 0
                    let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
                        .contains(.shouldResume)
                    if shouldResume, !self.primaryOtherAudioIsSounding,
                       !self.hasLiveCall {
                        // Short interruption/call over, system says
                        // resume: come back at once.
                        self.attemptResume(generation: generation)
                    } else {
                        // No shouldResume (voice note ended, other
                        // app released), or primary still sounding:
                        // fast bounded probes judged by primary
                        // audio only -- an idle session left active
                        // by WhatsApp must not delay the resume.
                        self.scheduleQuietResume(generation: generation,
                                                 delays: [0.25, 1.2, 3.0, 8.0, 20.0])
                    }
                }
            }
        }
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                guard let self,
                      let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: raw)
                else { return }
                if reason == .oldDeviceUnavailable {
                    // Headphones out: pause, never blast the speaker.
                    self.pause()
                } else if reason == .newDeviceAvailable,
                          self.resumeAfterInterruption, !self.userStopped,
                          !self.isPlaying {
                    // Headphones back in while a resume is owed.
                    self.scheduleQuietResume(generation: self.audioGeneration,
                                             delays: [0.25, 1.5, 4.0])
                }
            }
        }
    }

    // MARK: - Session

    // MARK: Balanced audio ownership
    // Excel: "THEMIS fight other audios for play. Cant it be good
    // and balanced?" Policy: an explicit play/DJ/skip tap may take
    // audio; a short interruption resumes on ended+shouldResume or
    // after other audio is truly quiet; another app intentionally
    // sounding is yielded to -- no repeated setActive/play against
    // it; merely opening/foregrounding THEMIS never steals; a
    // manual pause always wins. Every timer below is generation-
    // guarded and capped.

    /// Another app with a nonmixable session is sounding (call,
    /// voice note, another player). Apple's recommended hint for
    /// "primary audio from another app is playing".
    private var primaryOtherAudioIsSounding: Bool {
        AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
    }

    /// Any other audio at all, mixable included. Broader, and it
    /// can blip during Bluetooth route changes, so auto-resume
    /// only trusts it through the double-quiet confirmation.
    private var anyOtherAudioIsSounding: Bool {
        let session = AVAudioSession.sharedInstance()
        return session.isOtherAudioPlaying
            || session.secondaryAudioShouldBeSilencedHint
    }

    /// The exact volume playback should sit at when not ducked:
    /// the listener's manual volume, else the loudness gain.
    private var exactVolume: Float { manualVolume ?? loudnessFactor }

    /// Exact volume, or the approved DJ duck level under a voice.
    private var targetVolume: Float {
        djDucked ? exactVolume * 0.07 : exactVolume
    }

    private var explicitClaimIsFresh: Bool {
        guard let at = lastExplicitAudioClaimAt else { return false }
        return Date().timeIntervalSince(at) < 45 || claimFreshForCurrentLoad
    }

    /// Build 172: an explicit claim made for the load now in flight
    /// stays fresh for that whole load (bounded by the 35s cold
    /// deadline), instead of expiring at 45s while a slow resolve
    /// was still running and landing the ready item PAUSED -- the
    /// exact 90s-then-pause+play-instant symptom. The claim must
    /// belong to this load (stamped just before/at loadCurrent).
    private var claimFreshForCurrentLoad: Bool {
        guard playbackIntent, !userStopped,
              let claim = lastExplicitAudioClaimAt,
              let load = loadStartedAt,
              claim >= load.addingTimeInterval(-5) else { return false }
        if let deadline = coldDeadlineAt { return Date() < deadline }
        return Date().timeIntervalSince(load) < 45
    }

    /// Other audio that STARTED after the listener's tap for this
    /// load is a newer choice and wins (yielding load); other audio
    /// already sounding at the tap loses to the explicit tap.
    private var otherAudioStartedAfterClaim: Bool {
        guard anyOtherAudioIsSounding, !otherAudioSoundingAtClaim,
              let claim = lastExplicitAudioClaimAt,
              let load = loadStartedAt,
              claim >= load.addingTimeInterval(-5) else { return false }
        return true
    }

    /// Seconds left on this load's single cold deadline, if any.
    private var coldRemaining: TimeInterval? {
        coldDeadlineAt.map { $0.timeIntervalSinceNow }
    }

    private func cancelColdLosers(exceptOwner: Bool = false) {
        if coldResolveTask != nil || coldWatchTask != nil || coldRecoverTask != nil {
            PlaybackDiag.bump("cold-cancelled-loser")
        }
        coldResolveTask?.cancel(); coldResolveTask = nil; coldResolveInFlight = false
        coldWatchTask?.cancel(); coldWatchTask = nil
        coldRecoverTask?.cancel(); coldRecoverTask = nil
        if !exceptOwner {
            coldOwnerTask?.cancel(); coldOwnerTask = nil
            coldDeadlineAt = nil; coldTrackId = nil
        }
    }

    @discardableResult
    private func bumpAudioGeneration() -> Int {
        audioGeneration += 1
        return audioGeneration
    }

    /// The listener explicitly chose THEMIS (play / DJ / skip /
    /// widget resume): it may take audio now, and every pending
    /// auto-resume/watchdog timer from before the tap is stale.
    private func claimAudioForExplicitPlay() {
        bumpAudioGeneration()
        otherAudioStreakStart = nil
        interruptionPrimarySince = nil
        videoParked = false
        parkedQuietSince = nil
        if otherAudioDucked {
            otherAudioDucked = false
            if !djDucked, fadeTask == nil { player.volume = exactVolume }
        }
        lastExplicitAudioClaimAt = Date()
        otherAudioSoundingAtClaim = anyOtherAudioIsSounding
        resumeAfterInterruption = false
        resumeRetries = 0
    }

    /// Park for another app (bundle 186, Excel Dec 27: video in
    /// another app ducked THEMIS, then paused it, and he had to
    /// tap play again). The old yield cleared the owed resume and
    /// playback intent, so interruption-ended / quiet / foreground
    /// all had nothing to resume. Park instead: pause while the
    /// other app sounds, KEEP the owed resume + intent, save state
    /// and shed memory so a long park is not a background kill
    /// losing the song. Auto-resume fires on interruption-ended,
    /// on sustained quiet (3.5s double-confirm, not a clip gap),
    /// or on foreground return -- no tap. A manual/lockscreen
    /// pause still clears everything via pause().
    private func parkForOtherApp() {
        let generation = bumpAudioGeneration()
        otherAudioStreakStart = nil
        otherAudioDucked = false
        videoParked = true
        parkedQuietSince = nil
        sessionIsActive = false
        resumeAfterInterruption = true
        resumeRetries = 0
        resumeReloadTried = false
        playbackIntent = true
        cancelCrossfade()
        player.pause()
        idlePlayer.pause()
        isPlaying = false
        isLoading = false
        if !djDucked, fadeTask == nil { player.volume = exactVolume }
        saveLastPlayed()
        UserDefaults.standard.synchronize()
        shedMemory(keepCurrentArt: true)
        publishNowPlaying(reloadWidget: true)
        // Polite deactivation: the other app owns audio now.
        // attemptResume re-activates when it is quiet again.
        try? AVAudioSession.sharedInstance()
            .setActive(false, options: .notifyOthersOnDeactivation)
        // Video/long-form park: resume only after primary audio
        // has been quiet for a sustained 4s confirm (never over
        // the video, never in a gap between clips), on
        // interruption-ended, foreground return, or explicit tap.
        scheduleQuietResume(generation: generation,
                            delays: [6.0, 15.0, 30.0, 60.0, 120.0, 300.0],
                            confirmDelay: 4.0)
    }

    /// 0.5s takeover watch. Runs while the app is alive
    /// (background audio keeps it alive while playing; an
    /// interruption gives it time to classify before suspend).
    /// Explicit THEMIS claim in the last 15s is exempt: the
    /// listener just chose THEMIS, give the video app time to
    /// pause itself instead of yielding straight back.
    private func checkOtherAudioTakeover() {
        guard playbackIntent, !userStopped, hasTrack else {
            otherAudioStreakStart = nil
            return
        }
        if let at = lastExplicitAudioClaimAt,
           Date().timeIntervalSince(at) < 15 {
            otherAudioStreakStart = nil
            return
        }
        // Build 172: a cold load in flight under an explicit claim
        // is not a takeover target. Yielding here killed intent
        // mid-resolve; setCurrentItem decides (yield only if the
        // other audio started after the tap).
        if claimFreshForCurrentLoad, position < 1,
           player.timeControlStatus != .playing {
            otherAudioStreakStart = nil
            return
        }
        // Build 207 silent-ticking heal: intent + rate but our
        // session is not active = position moves, nothing sounds
        // (interrupted/deactivated under us). Reactivate at once
        // unless a call or primary other audio truly owns output.
        if playbackIntent, player.rate > 0, !sessionIsActive,
           !primaryOtherAudioIsSounding, !hasLiveCall,
           lastAutoResumeAttemptAt.map({ Date().timeIntervalSince($0) > 3 }) ?? true {
            lastAutoResumeAttemptAt = Date()
            if activateSession() {
                if !djDucked, fadeTask == nil { player.volume = targetVolume }
                player.play()
                isPlaying = player.timeControlStatus == .playing
                isLoading = !isPlaying
                publishNowPlaying(reloadWidget: true)
            }
            return
        }
        // Build 207 interrupted/parked classification, judged by
        // PRIMARY audio actually sounding -- never by an idle
        // session another app merely activated (WhatsApp open).
        if resumeAfterInterruption, !isPlaying, player.rate == 0 {
            if hasLiveCall {
                // Call owns audio; interruption-ended resumes us.
                // Never fight a call with setActive/play.
                interruptionPrimarySince = nil
                parkedQuietSince = nil
                return
            }
            if primaryOtherAudioIsSounding {
                // Voice note / video / other player sounding.
                parkedQuietSince = nil
                if interruptionPrimarySince == nil {
                    interruptionPrimarySince = Date()
                } else if !videoParked,
                          let since = interruptionPrimarySince,
                          Date().timeIntervalSince(since) >= 8 {
                    // Sustained primary, no call: video/long-form.
                    // Park -- no auto-resume over it. A voice note
                    // this long still resumes fast on its
                    // interruption-ended (which clears the park).
                    parkForOtherApp()
                }
                return
            }
            interruptionPrimarySince = nil
            if videoParked {
                // Only sustained quiet (4s) ends a video park, so
                // a gap between clips never reclaims audio. The
                // park's own quiet chain normally fires first;
                // this re-arms it if its bounded checks ran out.
                if parkedQuietSince == nil {
                    parkedQuietSince = Date()
                    return
                }
                if let quiet = parkedQuietSince,
                   Date().timeIntervalSince(quiet) >= 4,
                   !quietResumeChainActive {
                    videoParked = false
                    parkedQuietSince = nil
                    resumeRetries = 0
                    scheduleQuietResume(generation: audioGeneration,
                                        delays: [0.1], confirmDelay: 0.3)
                }
                return
            }
            // No primary, no call: idle app open, or a voice
            // note/call finished without an ended we could use.
            // Resume promptly; re-arm if an earlier bounded chain
            // ran out while the app stayed alive in background.
            if !quietResumeChainActive,
               lastAutoResumeAttemptAt.map({ Date().timeIntervalSince($0) > 6 }) ?? true {
                resumeRetries = 0
                scheduleQuietResume(generation: audioGeneration,
                                    delays: [0.1, 1.5, 4.0])
            }
            return
        }
        guard anyOtherAudioIsSounding, !hasLiveCall else {
            // Quiet again (or a call owns it): short sound over,
            // restore the duck and forget the streak.
            otherAudioStreakStart = nil
            if otherAudioDucked {
                otherAudioDucked = false
                if !djDucked, fadeTask == nil {
                    fadeVolumeForDJ(to: exactVolume, duration: 0.70)
                }
            }
            return
        }
        let now = Date()
        guard let start = otherAudioStreakStart else {
            otherAudioStreakStart = now
            // Mixable case: THEMIS is still sounding over the
            // video. Duck at once so the video is audible while
            // the streak proves it is sustained, not a blip.
            if player.rate > 0, !djDucked, fadeTask == nil {
                otherAudioDucked = true
                fadeVolumeForDJ(to: exactVolume * 0.15, duration: 0.30)
            }
            return
        }
        // Still sounding over mixable other audio (video feed):
        // ducked at once above; 4s sustained = takeover, park.
        // Short sounds (nav prompt, notification) pass under the
        // duck and full volume restores when they stop. The
        // interrupted/paused case is classified by primary audio
        // above and never reaches this streak.
        let limit: TimeInterval = 4.0
        if now.timeIntervalSince(start) >= limit {
            parkForOtherApp()
        }
    }

    /// Bounded quiet-confirmation watch for an owed resume.
    /// Build 207: "quiet" means no PRIMARY other audio and no
    /// live call -- an idle session another app merely activated
    /// (WhatsApp sitting open, isOtherAudioPlaying with no
    /// primary hint) is not sounding and must not block resume;
    /// gating on it was the open-WhatsApp silence that only
    /// opening THEMIS cured. Confirm is short (0.45s) for idle
    /// app / voice-note / call endings so music returns in under
    /// a second; the video park passes a sustained 4s confirm so
    /// a gap between clips never reclaims audio. A new schedule
    /// REPLACES the old chain (token check): the old dedupe kept
    /// a slow chain and silently dropped a faster re-arm.
    private func scheduleQuietResume(generation: Int, delays: [Double],
                                     confirmDelay: Double = 0.45) {
        quietResumeGeneration = generation
        quietResumeChainActive = true
        quietResumeChainToken += 1
        let token = quietResumeChainToken
        Task { @MainActor [weak self] in
            defer {
                if let self, self.quietResumeChainToken == token {
                    self.quietResumeChainActive = false
                }
            }
            var previousDelay = 0.0
            for delay in delays {
                try? await Task.sleep(nanoseconds: UInt64(max(0, delay - previousDelay) * 1_000_000_000))
                previousDelay = delay
                guard let self, token == self.quietResumeChainToken,
                      generation == self.audioGeneration,
                      self.resumeAfterInterruption, !self.userStopped,
                      !self.isPlaying else { return }
                guard !self.primaryOtherAudioIsSounding,
                      !self.hasLiveCall else { continue }
                try? await Task.sleep(nanoseconds: UInt64(confirmDelay * 1_000_000_000))
                previousDelay += confirmDelay
                guard token == self.quietResumeChainToken,
                      generation == self.audioGeneration,
                      self.resumeAfterInterruption, !self.userStopped,
                      !self.isPlaying,
                      !self.primaryOtherAudioIsSounding,
                      !self.hasLiveCall else { continue }
                self.attemptResume(generation: generation)
                return
            }
        }
    }

    @discardableResult
    private func activateSession() -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
            sessionIsActive = true
            return true
        } catch {
            sessionIsActive = false
            // Swallowing this was the opening-app silence: cold
            // launch activation can fail while another app owns
            // audio, player.play() then ticks silently and no
            // path ever re-activated. Callers that start playback
            // must verify via ensureAudibleAfterOpen().
            return false
        }
    }

    /// Audible watchdog for launch/foreground playback (Excel
    /// 2026-12-21: opening the app, sound goes silent, build155/159).
    /// Balanced version: if a resume is owed from an interruption,
    /// this is the same bounded quiet-confirmation watch as
    /// everywhere else -- foregrounding over a sounding call /
    /// player never steals. With no interruption owed, it keeps
    /// the open-silent fix (re-activate + re-play at 0.8/2.5/6s
    /// until output is proven) only while no other audio is
    /// sounding; primary other audio aborts the whole watchdog,
    /// mixable other audio skips activation at that check. Never
    /// starts a user-paused song (playbackIntent false).
    func ensureAudibleAfterOpen() {
        guard playbackIntent, !userStopped else { return }
        if resumeAfterInterruption {
            scheduleQuietResume(generation: audioGeneration,
                                delays: [0.6, 3.5, 9.0])
            return
        }
        let generation = audioGeneration
        guard ensureOpenScheduledGeneration != generation else { return }
        ensureOpenScheduledGeneration = generation
        Task { @MainActor [weak self] in
            let delays = [0.8, 2.5, 6.0]
            var previousDelay = 0.0
            for (index, delay) in delays.enumerated() {
                try? await Task.sleep(nanoseconds: UInt64(max(0, delay - previousDelay) * 1_000_000_000))
                previousDelay = delay
                guard let self, generation == self.audioGeneration,
                      self.playbackIntent, !self.userStopped,
                      self.player.currentItem != nil else { return }
                if self.primaryOtherAudioIsSounding || self.hasLiveCall {
                    // A call / voice note / another player is
                    // actually sounding: opening THEMIS alone must
                    // not steal. Abort the watchdog; an explicit
                    // play tap is how the listener takes audio back.
                    // An idle other session (no primary hint) does
                    // not block: reactivating over it is exactly
                    // the keep-playing fix.
                    self.bumpAudioGeneration()
                    return
                }
                _ = index
                let active = self.activateSession()
                if !self.djDucked, self.fadeTask == nil {
                    self.player.volume = self.exactVolume
                }
                if active, self.player.rate == 0,
                   self.installedTrackId == self.current?.id {
                    self.resetStallClock()
                    self.player.play()
                    self.isPlaying = self.player.timeControlStatus == .playing
                    self.isLoading = !self.isPlaying
                }
            }
            if self?.ensureOpenScheduledGeneration == generation {
                self?.ensureOpenScheduledGeneration = nil
            }
        }
    }

    // MARK: - Queue

    /// fromDJ: the DJ's own queue installs (fresh entry / Switch
    /// mood queue). Every other caller is an explicit user pick
    /// (search, library, album, playlist, Discover, liked, chat,
    /// profile...) and ENDS any DJ session first (Excel
    /// 2026-12-23): pill/wave clear, commentary stops, pending
    /// fresh entry cancels, pre-DJ snapshot drops. playSingle
    /// routes through here, so single-tap plays end DJ too.
    /// DJ next/previous/set-boundary advance never call play(),
    /// so they never end the session.
    func play(_ tracks: [Track], startAt start: Int = 0, artist: String? = nil, startSeconds: Double = 0, fromDJ: Bool = false) {
        if !fromDJ {
            DJSetCoordinator.shared.endSessionForExplicitPlay(
                tracks: tracks, startAt: start)
        }
        userPlayedThisLaunch = true
        claimAudioForExplicitPlay()
        tailRetryTask?.cancel(); tailRetryTask = nil; tailRetryCount = 0
        // Explicit play owns playback: a note/recap preview must not
        // keep sounding (or resume the old song) under the new pick.
        stopRecapPreview(resumePrevious: false)
        playbackIntent = true
        userStopped = false
        let blocked = Set(UserDefaults.standard.stringArray(forKey: "dontRecommend") ?? [])
        let playable = HiddenSongs.visible(tracks.filter { $0.isPlayable && !blocked.contains($0.id) && !blocked.contains($0.videoId ?? "") })
        guard !playable.isEmpty else { return }
        // The user chose this music: flow is no longer driving.
        isAutomixing = false
        // A list the user picked (playlist / album / shelf) is theirs,
        // not the recommender's: it never re-seeds.
        isRadioQueue = false
        radioSeedId = nil
        circleSuggestionIds = []
        circlePinnedSeed = nil
        // An artist shelf hands its artist along, and the queue then keeps
        // topping up from that artist's world. Any other play clears it.
        // Cleaned (" - Topic"/VEVO off) and Unknown means no context.
        let cleanArtist = artist?.themisArtist
        radioArtist = (cleanArtist?.isUnknownArtist ?? true) ? nil : cleanArtist
        // New explicit play = new context: any refill still fetching
        // for the previous one is stale and must not land here.
        queueContextGeneration += 1
        // Capture the track that is actually playing BEFORE swapping the
        // queue: capturing it after the swap reads the new queue's track at
        // the old index, which made Shuffle resume the same audio.
        let wanted = current?.id
        queue = playable
        explicitQueueIds = playable.map(\.id)
        // A list the user picked replaces the queue outright: any
        // picks queued into the old queue belonged to it, not this one.
        userQueuedIds = []
        index = min(max(0, start), playable.count - 1)
        if let wanted, playable[index].id == wanted, player.currentItem != nil {
            resume()
            if startSeconds > 0 { seek(startSeconds) }
            return
        }
        loadCurrent(autoplay: true, startSeconds: startSeconds)
    }

    /// Play one song and keep going: the queue is topped up with the
    /// recommender's radio for it, so the end of the list is never a dead end.
    ///
    /// Artist context (build 89, the datfootdive -> Strei drift): a
    /// single tapped in search / on an artist page / in Discover
    /// carries its artist, and refill runs artistRadio for THAT
    /// artist before any generic radio. Callers that know a better
    /// context pass `artist:`; otherwise the track's own artist is
    /// the context. An Unknown artist sets no context, so refill
    /// falls through to the server's coherent-only radio for the
    /// seed instead of inventing one.
    func playSingle(_ track: Track, startAt startSeconds: Double = 0,
                    artist contextArtist: String? = nil) {
        consecutiveFailures = 0
        userPlayedThisLaunch = true
        let context = (contextArtist ?? track.artist).themisArtist
        // play() stores this as radioArtist; topUpRadio/extendQueue
        // already try artistRadio(radioArtist) first.
        play([track], startAt: 0,
             artist: context.isUnknownArtist ? nil : context,
             startSeconds: startSeconds)
        isRadioQueue = true
        radioSeedId = track.id
        if let videoId = track.videoId { topUpRadio(seed: videoId) }
    }

    /// Claim the refill slot: false when a fresh refill is already in
    /// flight, true otherwise (free, or stale -- the old flag is reset).
    private func claimExtending() -> Bool {
        guard !extending || isExtendingStale else { return false }
        extending = true
        extendingSince = Date()
        return true
    }

    /// True when refill has an artist to stay with. With a context,
    /// refill is artistRadio ONLY (that artist + the server's
    /// similar-sound picks): falling through to flow/generic radio
    /// when artistRadio came back short is how Cross drifted into
    /// Marginalia/Eja. A short queue that ends beats unrelated
    /// songs; extendQueue retries artistRadio at the tail.
    private var hasArtistContext: Bool {
        guard let artist = radioArtist else { return false }
        return !artist.isUnknownArtist
    }

    private func releaseExtending() {
        extending = false
        extendingSince = nil
    }

    /// One retry for a transient failure: a single 500 / blip must not
    /// leave the queue stale. Returns nil only if both attempts fail.
    private func retryOnce<T>(_ work: () async throws -> T) async -> T? {
        if let v = try? await work() { return v }
        return try? await work()
    }

    /// Bundle 182 single horizon owner: horizon 10, refill at
    /// <=3 upcoming, append-never-clear, for EVERY queue kind
    /// (radio, playlist, album, restored). Before this, the tick
    /// refill was gated on isRadioQueue, restore never refilled,
    /// and an explicit list simply ended -- then extendQueue's
    /// one shot at the tail was the only chance, and its failure
    /// was permanent silence. Metadata fetch only; never loads
    /// audio, never moves index, never clears upcoming.
    func ensureQueueHorizon(reason: String) {
        guard !circleGuestMode else { return }
        guard let cur = current, let vid = cur.videoId,
              upcomingCount <= 3 else { return }
        guard !extending || isExtendingStale else { return }
        // Throttle repeat triggers (tick/sheet/track-change can
        // coincide), but an EMPTY upcoming always retries: that
        // is the silence case, not a nicety.
        if upcomingCount > 0,
           let last = lastHorizonAttemptAt,
           Date().timeIntervalSince(last) < 15 { return }
        lastHorizonAttemptAt = Date()
        print("[THEMIS-QUEUE] horizon refill reason=\(reason) upcoming=\(upcomingCount) seed=\(cur.displayTitle) — \(cur.displayArtist)")
        if currentIsCircleSuggestion, let pinned = circlePinnedSeed,
           let pinnedVid = pinned.videoId {
            topUpRadio(seed: pinnedVid, seedTrack: pinned)
        } else {
            topUpRadio(seed: vid, seedTrack: cur)
        }
        // Bundle 184: paused cold restore has no tick to retry a
        // failed/empty refill, so the queue reopened empty and
        // Next hit the tail error. Bounded backoff while the
        // same track is current and upcoming is still empty.
        if upcomingCount == 0, reason != "restore-retry" {
            let seedId = cur.id
            Task { @MainActor [weak self] in
                for delay in [6.0, 15.0, 45.0] {
                    try? await Task.sleep(for: .seconds(delay))
                    guard let self, self.current?.id == seedId,
                          self.upcomingCount == 0 else { return }
                    self.lastHorizonAttemptAt = nil
                    self.ensureQueueHorizon(reason: "restore-retry")
                }
            }
        }
    }

    /// Like/full-listen entry point: top up the tail seeded from
    /// the track playing now.
    func topUpFromCurrent(reason: String) {
        // Bundle195: FlowMix OFF = no refill, both platforms.
        guard flowMixOn else { return }
        guard !circleGuestMode else { return }
        guard let cur = current, let vid = cur.videoId else { return }
        print("[THEMIS-QUEUE] topup trigger=\(reason) seed=\(cur.displayTitle) — \(cur.displayArtist)")
        if reason == "like" {
            sessionPositiveArtists[cur.displayArtist.lowercased(), default: 0] += 1
        }
        if currentIsCircleSuggestion, let pinned = circlePinnedSeed,
           let pinnedVid = pinned.videoId {
            topUpRadio(seed: pinnedVid, seedTrack: pinned,
                       allowBeyondHorizon: true)
        } else {
            topUpRadio(seed: vid, seedTrack: cur, allowBeyondHorizon: true)
        }
    }

    private func topUpRadio(seed: String, seedTrack: Track? = nil, allowBeyondHorizon: Bool = false, attempt: Int = 0, generation entryGeneration: Int? = nil) {
        let entryGeneration = entryGeneration ?? queueContextGeneration
        guard claimExtending() else {
            // A refill is already in flight: a like/full-listen
            // trigger must not be silently dropped. Retry shortly
            // (bounded) once the slot frees.
            if attempt < 2 {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(3))
                    self?.topUpRadio(seed: seed, seedTrack: seedTrack, allowBeyondHorizon: allowBeyondHorizon, attempt: attempt + 1, generation: entryGeneration)
                }
            }
            return
        }
        // Seeded-current top-ups follow the seed track's artist;
        // unseeded refills keep the pinned radio context.
        let seedArtist = seedTrack.flatMap {
            $0.displayArtist.isUnknownArtist ? nil : $0.displayArtist.themisArtist
        }
        // Context switched while this waited for the refill slot:
        // its seed belongs to the old artist. Drop it and refill
        // for the track playing now (alternating fakemink/VIØXS
        // switches must never land each other's rows).
        guard entryGeneration == queueContextGeneration else {
            releaseExtending()
            print("[THEMIS-QUEUE] stale refill retry dropped seed=\(seedArtist ?? "none") now=\(radioArtist ?? current?.displayArtist ?? "none")")
            if upcomingCount < 10 { topUpFromCurrent(reason: "stale-retry") }
            return
        }
        let contextArtist = seedArtist ?? radioArtist
        let generation = entryGeneration
        Task { [weak self] in
            defer { self?.releaseExtending() }
            guard let self else { return }
            // Stale-refill guard: the user switched context while
            // this fetched. Drop the rows and refill for the track
            // playing NOW instead of landing the old artist ahead
            // of the new queue.
            var staleReported = false
            @MainActor func stale() -> Bool {
                guard generation != self.queueContextGeneration else { return false }
                if staleReported { return true }
                staleReported = true
                print("[THEMIS-QUEUE] stale refill dropped context=\(contextArtist ?? "none") now=\(self.radioArtist ?? self.current?.displayArtist ?? "none")")
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(1))
                    guard let self, self.upcomingCount < 10 else { return }
                    self.topUpFromCurrent(reason: "stale-refill")
                }
                return true
            }
            let queued = self.queue.map { $0.id }
            // Bundle191: FlowMix was unreachable here -- seedArtist is
            // always derived from the seed track, so contextArtist was
            // never nil and the flow branch below never ran. FlowMix
            // now drives refill whenever no artist shelf is pinned
            // (radioArtist nil); a pinned shelf still wins (no drift).
            if self.radioArtist == nil, self.flowMixOn, self.upcomingCount < 10,
               let flow = await self.retryOnce({
                   try await API.shared.flow(seedVideoId: seed,
                                             userId: Session.shared.userId,
                                             exclude: queued)
               }),
               !flow.isEmpty, !stale(), self.enqueueNext(flow, allowBeyondHorizon: allowBeyondHorizon) > 0 {
                self.isAutomixing = true
                print("[THEMIS-MIX] FlowMix refill queued upcoming=\(self.upcomingCount)")
                return
            }
            // An artist radio is running: stay in that artist's world
            // (more of them, similar artists, same-feel tracks), endlessly.
            if let artist = contextArtist,
               let radio = await self.retryOnce({
                   try await API.shared.artistRadio(
                       artist: artist, userId: Session.shared.userId,
                       exclude: queued)
               }),
               !radio.isEmpty, !stale(), self.enqueueNext(radio, allowBeyondHorizon: allowBeyondHorizon, seedArtist: contextArtist) > 0, self.upcomingCount >= 10 {
                // Artist radio, not automixing: the pill stays for flow.
                return
            }
            if stale() { return }
            // With an artist context, NEVER fall through to personal
            // Flow: Flow is listening-habit mix, so a short Tems
            // artist-radio topped up with Alex G (indie habit) --
            // exactly the drift Excel heard. Short gated queue wins.
            if contextArtist == nil, self.flowMixOn, self.upcomingCount < 10,
               let flow = await self.retryOnce({
                   try await API.shared.flow(seedVideoId: seed,
                                             userId: Session.shared.userId,
                                             exclude: queued)
               }),
               !flow.isEmpty, !stale(), self.enqueueNext(flow, allowBeyondHorizon: allowBeyondHorizon, seedArtist: contextArtist) > 0, self.upcomingCount >= 10 {
                self.isAutomixing = true
                return
            }
            if self.upcomingCount < 10,
               let radio = await self.retryOnce({
                try await API.shared.radio(seedVideoId: seed,
                                           userId: Session.shared.userId,
                                           exclude: queued)
            }),
               !radio.isEmpty, !stale(), self.enqueueNext(radio, allowBeyondHorizon: allowBeyondHorizon, seedArtist: contextArtist) > 0, self.upcomingCount >= 10 {
                return
            }
            if stale() { return }
            // Every fetch failed or handed back only duplicates: fall
            // back to a fresh fetch for the track playing NOW (its
            // artist's radio), then radio from an earlier queue track
            // -- the same fallbacks extendQueue has -- instead of
            // leaving the stale queue silently in place.
            if let artist = self.current?.artist,
               let radio = await self.retryOnce({
                   try await API.shared.artistRadio(
                       artist: artist, userId: Session.shared.userId,
                       exclude: queued)
               }),
               !radio.isEmpty, !stale(), self.enqueueNext(radio, allowBeyondHorizon: allowBeyondHorizon, seedArtist: contextArtist) > 0, self.upcomingCount >= 10 {
                return
            }
            // Earlier-track radio only with no artist context: an
            // earlier track may be the OLD context (Alex G) and its
            // radio would re-import that world into Tems' queue.
            if contextArtist == nil, self.upcomingCount < 10 {
                for track in self.queue.reversed().prefix(3) where track.videoId != seed {
                    if let vid = track.videoId,
                       let radio = try? await API.shared.radio(seedVideoId: vid,
                                                               userId: Session.shared.userId,
                                                               exclude: queued),
                       !radio.isEmpty, !stale(), self.enqueueNext(radio, allowBeyondHorizon: allowBeyondHorizon, seedArtist: contextArtist) > 0, self.upcomingCount >= 10 {
                        return
                    }
                }
            }
        }
    }

    /// Fetch more tracks when the queue runs out. `next` used to pause at the
    /// last item, which felt like the queue had capped out.
    /// Endless: the refill must actually add something. The server could
    /// hand back the same tracks that are already queued, and enqueueNext
    /// dedupes those away, so a refill could add zero and playback stopped
    /// even though the queue "had" 30 tracks. Flow now takes the whole
    /// queue as exclude; if a fetch still adds nothing, fall back to the
    /// last track's artist radio, then to radio from an earlier queue
    /// track. Only when every fallback is empty does the caller stop.
    @discardableResult
    private func extendQueue(from seedIn: String) async -> Bool {
        guard !circleGuestMode else { return false }
        // Approved suggestion at the tail: extend from the pinned
        // previous host context, never the suggestion's genre.
        let seed = (currentIsCircleSuggestion
            ? circlePinnedSeed?.videoId : nil) ?? seedIn
        let entryGeneration = queueContextGeneration
        if extending {
            // A top-up is already in flight for this song; wait for it
            // to land (up to 10s -- a slow 3G refill that landed just
            // after the old 3s wait used to make Next give up and pause
            // while the queue refilled a second later). A stale flag
            // does not wait at all: claimExtending below resets it.
            for _ in 0..<100 where extending && !isExtendingStale {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        guard claimExtending() else { return false }
        defer { releaseExtending() }
        // Switched context while waiting: the new play's own refill
        // owns the queue now.
        guard entryGeneration == queueContextGeneration else { return false }
        let generation = entryGeneration
        let queued = queue.map { $0.id }
        // An artist radio is running: stay in that artist's world.
        if let artist = radioArtist,
           let radio = try? await API.shared.artistRadio(
               artist: artist, userId: Session.shared.userId,
               exclude: queued),
           !radio.isEmpty, generation == queueContextGeneration, enqueueNext(radio) > 0 {
            // Artist radio, not automixing: the pill stays for flow.
            return true
        }
        if !hasArtistContext, flowMixOn,
           let flow = try? await API.shared.flow(seedVideoId: seed,
                                                 userId: Session.shared.userId,
                                                 exclude: queued),
           !flow.isEmpty, generation == queueContextGeneration, enqueueNext(flow) > 0 {
            isAutomixing = true
            return true
        }
        // Bundle 182: generic radio is no longer skipped when an
        // artist context exists. artistRadio above already had
        // first claim; if it added nothing, the server's
        // coherent-only radio for THIS seed (same artist / genre,
        // fail-closed server-side) is the honest next source --
        // skipping it is how a niche artist (Death in June)
        // dead-ended while a same-scene answer existed.
        if let radio = try? await API.shared.radio(seedVideoId: seed,
                                                   userId: Session.shared.userId,
                                                   exclude: queued),
           !radio.isEmpty, generation == queueContextGeneration, enqueueNext(radio) > 0 {
            return true
        }
        // Nothing new from the seed: the last track's artist radio (with
        // the whole queue excluded), then radio from an earlier queue
        // track, so the queue never just ends on a refill that came back
        // all duplicates.
        if let artist = current?.artist,
           let radio = try? await API.shared.artistRadio(
               artist: artist, userId: Session.shared.userId,
               exclude: queued),
           !radio.isEmpty, generation == queueContextGeneration, enqueueNext(radio) > 0 {
            return true
        }
        // Earlier-track radio: same-artist earlier tracks only
        // when a context is pinned (an old-context track must not
        // re-import its world); any earlier track when none is.
        for track in queue.reversed().prefix(3) where track.videoId != seed {
            if hasArtistContext,
               track.displayArtist.lowercased()
                   != (radioArtist ?? "").lowercased() { continue }
            if let vid = track.videoId,
               let radio = try? await API.shared.radio(seedVideoId: vid,
                                                       userId: Session.shared.userId,
                                                       exclude: queued),
               !radio.isEmpty, generation == queueContextGeneration, enqueueNext(radio) > 0 {
                return true
            }
        }
        return false
    }

    func toggle() {
        // Loading is not a dead button: tapping pause while a track
        // resolves records the intent, and the late resolve then
        // loads paused (setCurrentItem honours playbackIntent)
        // instead of starting over the listener.
        if isLoading && !isPlaying {
            // Bundle 182: a load the user never asked for (cold
            // restore preload, refill advance before any tap this
            // launch) must not read as "playing" that the first
            // tap pauses. That was Excel's pause-then-play dance
            // after a background kill. First tap = play.
            if !userPlayedThisLaunch {
                resume()
                return
            }
            // Build 156: pressing play on a WEDGED cold load must
            // unstick it, not cancel the intent (cold DJ -> manual
            // play -> stuck, Excel 2026-12-21). A young load can
            // still be cancelled by tapping; a load older than 8s
            // at 0:00 force-recovers device-first or skips+toast.
            let age = loadStartedAt.map { Date().timeIntervalSince($0) } ?? 99
            if age > 8, position <= 0.5, let track = current,
               let vid = track.videoId {
                claimAudioForExplicitPlay()
                playbackIntent = true
                userStopped = false
                userPlayedThisLaunch = true
                activateSession()
                // Build 172: an explicit tap on a wedged load is a
                // NEW load generation with its own 35s deadline --
                // otherwise the one-recover guard could make the
                // tap a no-op after an earlier recover was spent.
                loadGeneration += 1
                cancelColdLosers()
                loadStartedAt = Date()
                beginColdDeadline(track: track, videoId: vid,
                                  quality: isDataSaver ? "low" : "high",
                                  generation: loadGeneration)
                recoverColdStart(track: track, videoId: vid,
                                 quality: isDataSaver ? "low" : "high",
                                 error: nil)
            } else {
                pause()
            }
            return
        }
        // Build 207: "playing" on a deactivated session is silent
        // ticking -- a tap must reactivate, not pause.
        if isPlaying, !sessionIsActive {
            resume()
            return
        }
        isPlaying ? pause() : resume()
    }

    /// Widget play button: toggle the current track, or resume the last
    /// played track when nothing is loaded (so the button works even
    /// after a force-close).
    func toggleOrResumeLast() {
        if current != nil {
            toggle()
        } else {
            // Nothing loaded: restore the last-played track and play it
            // -- the user tapped the resume widget, so this is explicit.
            restoreLastPlayed(autoplay: true)
        }
    }

    /// Widget Next/Previous, including a cold launch from the widget.
    /// loadCurrent(autoplay:) is gated on userPlayedThisLaunch (the
    /// no-autoplay-on-open rule), which a widget tap that launched
    /// the app never set -- so Next/Previous loaded the track PAUSED
    /// and the tap looked inert. The tap IS the explicit play, so
    /// set the flag here, exactly as resume()/play() do. Nothing
    /// loaded (saved queue not restored): resume the last song
    /// instead of skipping from nothing.
    func widgetNext() {
        consecutiveFailures = 0
        userPlayedThisLaunch = true
        if current == nil { restoreLastPlayed(autoplay: true) } else { next() }
    }

    func widgetPrevious() {
        consecutiveFailures = 0
        userPlayedThisLaunch = true
        if current == nil { restoreLastPlayed(autoplay: true) } else { previous() }
    }

    /// Act on a widget AppIntent command (toggle-play / next /
    /// previous / resume-last) written into the shared Keychain. The nonce makes
    /// each tap fire exactly once, even though the time observer
    /// and the timer both poll. Format is "name:nonce:unix-timestamp"
    /// (see WidgetCommand.send). A command older than ~60s is IGNORED:
    /// it was tapped while the app was dead/suspended and the user has
    /// long since moved on -- firing it on a later launch is what made
    /// the app auto-play on open. An old two-part "name:nonce" command
    /// (pre-1.17de widget) is stale by definition and ignored too.
    func checkWidgetCommands() {
        guard let raw = ThemisKeychain.loadCommand(), !raw.isEmpty else { return }
        let parts = raw.split(separator: ":").map(String.init)
        guard parts.count == 3 else { ThemisKeychain.clearCommand(); return }
        let (name, nonce, tsString) = (parts[0], parts[1], parts[2])
        guard let ts = Double(tsString) else { ThemisKeychain.clearCommand(); return }
        // Build 64 hard rule: no auto-resume on open. A command from
        // a previous session never fires. 20s grace before process
        // start: an openAppWhenRun intent tap writes its command and
        // THEN iOS launches the app, so the tap that launched us is
        // legitimately a second or two older than the process. A
        // stale command from an earlier session is minutes/hours old
        // and still rejected (here and by the 60s rule below).
        if ts < Self.processLaunchedAt - 20 {
            ThemisKeychain.clearCommand()
            return
        }
        if Date().timeIntervalSince1970 - ts > 60 {
            // Stale: clear it so it can never fire later, and do nothing.
            ThemisKeychain.clearCommand()
            return
        }
        guard nonce != lastWidgetCommandNonce else { return }
        lastWidgetCommandNonce = nonce
        ThemisKeychain.clearCommand()
        switch name {
        case "toggle-play": toggleOrResumeLast()
        case "next": widgetNext()
        case "previous": widgetPrevious()
        case "resume-last": resume()
        case "toggle-like":
            if let track = current {
                Task { @MainActor in
                    await LibraryState.shared.toggleLike(track)
                }
            }
        default: break
        }
    }

    func pause(fromPreview: Bool = false) {
        // Manual pause (or route unplug, which lands here) always
        // wins: bump the generation so every pending auto-resume /
        // watchdog timer is stale and can never restart playback.
        bumpAudioGeneration()
        resumeRetries = 0
        cancelCrossfade()
        awaitingConnectivity = false
        playbackIntent = false
        // The preview is the audible owner while it runs: a user /
        // lockscreen / route pause stops it too, and it must not
        // auto-resume the previous song afterwards. The preview's
        // own internal pause of the main track is exempt.
        if !fromPreview { stopRecapPreview(resumePrevious: false) }
        userStopped = true
        resumeAfterInterruption = false
        videoParked = false
        parkedQuietSince = nil
        interruptionPrimarySince = nil
        player.pause()
        // A user pause stops the mid-song retry loop too: the user
        // asked for silence, and a queued retry must not start the
        // song back up on its own.
        midSongStallTask?.cancel()
        midSongStallTask = nil
        // A manual pause owns the load: the cold deadline must not
        // skip a track the listener just paused.
        cancelColdLosers()
        midSongRetrying = false
        midSongBackoffPending = false
        tailRetryTask?.cancel(); tailRetryTask = nil; tailRetryCount = 0
        isPlaying = false
        // A pause mid-load must clear the loading flag too, or the
        // button keeps showing pause on a song that is now paused.
        isLoading = false
        saveLastPlayed()
        UserDefaults.standard.synchronize()
        publishNowPlaying(reloadWidget: true)
        // Build 200: paused lockscreen must stay fullscreen.
        // Publish re-asserts installed keys; if tall never landed
        // (paused cold-restore), install the local cover still now.
        if #available(iOS 26.0, *), let cur = current, animatedTallRank < 1 {
            ensureCoverStillArtwork(for: cur)
        }
    }

    func resume(fromPreview: Bool = false) {
        consecutiveFailures = 0
        userPlayedThisLaunch = true
        claimAudioForExplicitPlay()
        if !fromPreview { stopRecapPreview(resumePrevious: false) }
        playbackIntent = true
        // No item yet (fresh launch, or the launch restore bailed): the
        // play button must still start the song. Load the current track
        // on the proxy fast path instead of swallowing the tap; when
        // nothing is loaded at all, restore the last played song first.
        userStopped = false
        // Bundle 185: an installed item for a DIFFERENT track
        // (resolve still in flight for the tapped song) must
        // never be played by a resume tap -- that was old audio
        // under the new title. Join the resolve / reload.
        if let cur = current, installedTrackId != cur.id {
            if coldResolveInFlight {
                isLoading = true
                publishNowPlaying(reloadWidget: true)
                return
            }
            loadCurrent(autoplay: true)
            return
        }
        guard player.currentItem != nil else {
            // Bundle 184: cold preload resolve still in flight --
            // join it (intent flags make it play on landing, see
            // startPhoneFirst) instead of loadCurrent cancelling
            // it and restarting the resolve from zero.
            if current != nil, coldResolveInFlight {
                isLoading = true
                publishNowPlaying(reloadWidget: true)
                return
            }
            if current != nil {
                // The player item was dropped (e.g. after a failure):
                // reload from the queue, resuming from the paused
                // position instead of restarting at 0.
                if position > 1 { pendingResumeAt = max(0, position - 1) }
                // Build 156: cold resume loads device-first. The
                // old preferProxy cold path went straight into
                // the /audio 502 wave and stuck at 0:00.
                loadCurrent(autoplay: true)
            } else {
                // No track at all: restore the last-played track and
                // play it -- resume() is only called from an explicit play.
                restoreLastPlayed(autoplay: true)
            }
            return
        }
        // A failed item never plays again: tapping play on it is a
        // no-op, which is how the player wedged silent and only a
        // force-close fixed it. The same goes for a track the player
        // stopped on after its mid-song retries ran out (lastError
        // set, item wedged but not .failed): tapping play must reload
        // the track (fresh resolve) instead of playing the dead item.
        // Bundle 184: "Couldn't load more songs" is a QUEUE
        // refill failure, not a dead current item. Treating it
        // as item failure reloaded the current track (fresh
        // resolve) instead of just playing the preloaded item.
        if lastError == "Couldn't load more songs — tap play to try again" {
            lastError = nil
            ensureQueueHorizon(reason: "resume-queue-retry")
        }
        if player.currentItem?.status == .failed || lastError != nil {
            // The last attempt failed: retry the resolve from scratch,
            // resuming from the paused position instead of 0.
            if position > 1 { pendingResumeAt = max(0, position - 1) }
            retryCount = 0
            midSongRetryCount = 0
            midSongRetrying = false
            loadCurrent(autoplay: true)
            return
        }
        // The stall detector's clock froze at the pause: while paused
        // the tick skips its stall block (isPlaying false, userStopped
        // true), so lastAdvanceAt is still the pre-pause time. Without
        // a reset, a pause longer than the 12s patience makes the very
        // first tick after resume read "frozen for 12s" and fire
        // retryMidSongStall, which re-resolves the track 2s later --
        // the play -> quiet -> play stutter. A resume is a new
        // playback epoch: restart the clock here, like loadCurrent
        // and seek do. (Resetting in pause() would NOT fix it: the
        // pause itself still accrues after that reset.)
        // Bundle 182: play on an ENDED item is a no-op (rate set
        // at end-of-media, nothing sounds, pause icon over
        // silence). Ended + next queued = advance; ended at the
        // tail = refill-and-advance, else replay from 0. Never
        // swallow the tap.
        let itemDur = player.currentItem?.duration.seconds ?? 0
        let endLimit = itemDur.isFinite && itemDur > 5 ? itemDur
            : (catalogueDuration > 5 ? catalogueDuration : 0)
        let rawPos = player.currentTime().seconds
        if endLimit > 5, rawPos.isFinite, rawPos >= endLimit - 1.5,
           !isConfirmedPlaying {
            lastError = nil
            tailRetryTask?.cancel(); tailRetryTask = nil
            if index + 1 < queue.count {
                advancingFor = nil
                index += 1
                loadCurrent(autoplay: true)
            } else if let seed = current?.videoId {
                isLoading = true
                Task { [weak self] in
                    guard let self else { return }
                    let added = await self.extendQueue(from: seed)
                    guard self.playbackIntent, !self.userStopped else { return }
                    if added, self.index + 1 < self.queue.count {
                        self.advancingFor = nil
                        self.index += 1
                        self.loadCurrent(autoplay: true)
                    } else {
                        // Still nothing honest to append: replay
                        // this track from 0 rather than sit at
                        // its end silent. Horizon refill keeps
                        // trying for the NEXT end.
                        self.position = 0
                        self.resetStallClock()
                        // Lane D: replay after a queue-end clear
                        // restores the session + stored art now
                        // (intent is on, so publish un-clears).
                        self.publishNowPlaying(reloadWidget: true)
                        self.activateSession()
                        self.player.seek(to: .zero) { [weak self] _ in
                            Task { @MainActor in
                                guard let self, self.playbackIntent,
                                      !self.userStopped else { return }
                                self.player.play()
                                self.isPlaying = self.player.timeControlStatus == .playing
                                self.isLoading = !self.isPlaying
                                self.ensureQueueHorizon(reason: "ended-replay")
                            }
                        }
                    }
                }
            } else {
                // No seed to refill from: replay from 0.
                position = 0
                publishNowPlaying(reloadWidget: true)
                activateSession()
                player.seek(to: .zero) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.playbackIntent,
                              !self.userStopped else { return }
                        self.player.play()
                        self.isLoading = self.player.timeControlStatus != .playing
                    }
                }
            }
            return
        }
        resetStallClock()
        userStopped = false
        resumeAfterInterruption = false
        fadeTask?.cancel(); fadeTask = nil
        // Build 207: the result was ignored -- if activation
        // failed (other app still holding the session) play()
        // ticked silently, the owed-resume flag had just been
        // cleared and the generation bumped, so nothing ever
        // retried: "pressing play silent". An explicit tap now
        // re-arms the bounded resume watch until audible.
        let activated = activateSession()
        // Bundle 185: PLAY FIRST. Artwork/lyrics/horizon/visualizer
        // used to start before player.play() and compete with the
        // first byte on cold resume; they now run after play(),
        // delayed past the first seconds of audio (below).
        // Exact manual/loudness volume (the old loudnessFactor
        // here silently dropped a manual volume), still ducked
        // if a DJ line is talking over the resume.
        player.volume = targetVolume
        player.play()
        isPlaying = player.timeControlStatus == .playing
        isLoading = !isPlaying
        if !activated || (player.rate == 0
                          && player.timeControlStatus == .paused) {
            // Not audible: say so honestly and keep trying inside
            // the bounded watch (primary/call still gate it, so a
            // tap during a call waits instead of fighting it).
            player.pause()
            isPlaying = false
            isLoading = true
            resumeAfterInterruption = true
            resumeRetries = 0
            scheduleQuietResume(generation: audioGeneration,
                                delays: [0.4, 1.2, 3.0, 7.0, 15.0])
        }
        publishNowPlaying(reloadWidget: true)
        // Build 200: resume re-asserts fullscreen still at once;
        // real animated upgrades later via deferred extras.
        if #available(iOS 26.0, *), let cur = current, animatedTallRank < 1 {
            ensureCoverStillArtwork(for: cur)
        }
        // Deferred extras, after audio has had first claim.
        let resumeTrack = current
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let self, self.current?.id == resumeTrack?.id,
                  self.playbackIntent, !self.userStopped else { return }
            if let cur = resumeTrack, self.deferredExtrasTrackId != cur.id {
                self.deferredExtrasTrackId = cur.id
                self.loadAnimatedArtwork(for: cur)
                self.loadTimedLyrics(for: cur)
            }
            self.ensureQueueHorizon(reason: "resume")
            AudioVisualizer.shared.startTimer()
        }
    }

    /// Called when the app comes back to the foreground. This only resumes
    /// when an interruption actually began while music was playing and its
    /// ``.ended`` never arrived (some apps release the session without one).
    /// A plain return to the app must NOT start playback: reopening THEMIS
    /// leaves the song on rest until the play button is tapped.
    // MARK: - DJ voice ducking / audible restore (build154)
    // Excel build153: DJ song duration ticked but no audio played.
    // The DJ voice session (.spokenAudio + .duckOthers, never
    // restored) left this player ducked while position advanced.
    // DJVoice now shares the music session; these hooks cover the
    // voice-joins-late path and prove output after DJ starts music.

    private var djDucked = false
    private var djDuckFadeTask: Task<Void, Never>?
    private var djDuckFadeGeneration = 0
    private var djDuckWatchdog: Task<Void, Never>?
    private var djDuckGeneration = 0

    /// Smooth DJ volume fade (smoothstep, exact landing). Duck
    /// quicker (voice clear at once), unduck slower (music swells
    /// back). A newer fade / manual volume / loudness supersedes.
    private func fadeVolumeForDJ(to target: Float, duration: Double) {
        djDuckFadeTask?.cancel()
        djDuckFadeGeneration += 1
        let generation = djDuckFadeGeneration
        let start = player.volume
        guard abs(target - start) > 0.001 else {
            player.volume = target
            djDuckFadeTask = nil
            return
        }
        djDuckFadeTask = Task { @MainActor [weak self] in
            let steps = 14
            for step in 1...steps {
                try? await Task.sleep(nanoseconds: UInt64(duration / Double(steps) * 1_000_000_000))
                guard let self, generation == self.djDuckFadeGeneration,
                      !Task.isCancelled else { return }
                if step == steps {
                    self.player.volume = target
                } else {
                    let t = Double(step) / Double(steps)
                    let eased = t * t * (3 - 2 * t)
                    self.player.volume = start + (target - start) * Float(eased)
                }
            }
            if self?.djDuckFadeGeneration == generation {
                self?.djDuckFadeTask = nil
            }
        }
    }

    /// Lower music under a DJ line; unduck fades back to the
    /// exact manual/loudness volume. Re-duck mid-unduck reverses.
    func duckForDJVoice() {
        djDucked = true
        // Build 156 approved duck level: 0.22 -> 0.07 under voice.
        fadeVolumeForDJ(to: exactVolume * 0.07, duration: 0.30)
        // Safety net for the whole stuck-duck class: a DJ line is
        // seconds long, so a duck still held after 25s means the
        // unduck was lost (voice stopped, generation guard,
        // talk-mode toggled mid-line). Hand the volume back
        // instead of playing mute with the clock running. A
        // re-duck (next line) bumps the generation and re-arms.
        djDuckGeneration += 1
        let gen = djDuckGeneration
        djDuckWatchdog?.cancel()
        djDuckWatchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            guard let self, !Task.isCancelled,
                  gen == self.djDuckGeneration, self.djDucked
            else { return }
            self.unduckAfterDJVoice()
        }
    }

    func unduckAfterDJVoice() {
        guard djDucked else { return }
        djDucked = false
        djDuckWatchdog?.cancel()
        djDuckWatchdog = nil
        if !primaryOtherAudioIsSounding {
            activateSession()
        }
        fadeVolumeForDJ(to: exactVolume, duration: 0.70)
    }

    /// After DJ starts/resumes music: session back to music
    /// config, volume restored (faded if ducked), rate-0 replay
    /// generation-guarded and yielded to primary other audio.
    func ensureAudibleAfterDJ() {
        if djDucked {
            unduckAfterDJVoice()
        } else if fadeTask == nil {
            player.volume = exactVolume
        }
        if !primaryOtherAudioIsSounding {
            activateSession()
        }
        let generation = audioGeneration
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(0.8))
            guard let self, generation == self.audioGeneration,
                  self.playbackIntent, !self.userStopped,
                  self.player.currentItem != nil,
                  !self.primaryOtherAudioIsSounding else { return }
            self.activateSession()
            if !self.djDucked, self.fadeTask == nil {
                self.player.volume = self.exactVolume
            }
            if self.player.rate == 0 {
                self.player.play()
                self.isPlaying = self.player.timeControlStatus == .playing
                self.isLoading = !self.isPlaying
            }
        }
    }

    /// Cold DJ start (Excel 2026-12-21: cold app, DJ tapped, no
    /// voice and track does not autoplay -- must press play;
    /// warm app already playing works). Root causes, generally:
    /// 1. resume() with no item loaded (cold restore is paused
    ///    with NO item) loaded preferProxy -- straight into the
    ///    /audio 502 wave. The second, manual press of play took
    ///    the failed-item branch -> loadCurrent() phone-first ->
    ///    direct -> played. DJ now loads device-first like play.
    /// 2. Nothing re-activated the audio session on the cold DJ
    ///    path before heartbeat/voice/music; a session that
    ///    failed to activate at launch (another app owned audio)
    ///    stayed silent. Activate here, with retries.
    /// Returns false only when there is no track at all (caller
    /// fetches the feed queue). A DJ tap is an explicit claim:
    /// it may take audio from another app.
    @discardableResult
    func startDJPlayback() -> Bool {
        consecutiveFailures = 0
        userPlayedThisLaunch = true
        claimAudioForExplicitPlay()
        playbackIntent = true
        userStopped = false
        activateSession()
        if current == nil { restoreLastPlayed(autoplay: true) }
        guard current != nil else { return false }
        if player.currentItem == nil
            || player.currentItem?.status == .failed || lastError != nil {
            retryCount = 0
            midSongRetryCount = 0
            midSongRetrying = false
            if position > 1 { pendingResumeAt = max(0, position - 1) }
            loadCurrent(autoplay: true)  // device-first, never preferProxy
        } else {
            resetStallClock()
            player.volume = targetVolume
            player.play()
            isPlaying = player.timeControlStatus == .playing
            isLoading = !isPlaying
        }
        ensureAudibleAfterDJ()
        return true
    }

    /// Foreground return with a resume still owed (interruption
    /// ended without shouldResume, quiet watch capped out, media
    /// reset): re-arm one bounded quiet-confirmation watch under
    /// a fresh generation. If another app is sounding, every
    /// check yields -- returning to THEMIS never steals.
    func resumeIfInterrupted() {
        guard userPlayedThisLaunch, hasTrack, resumeAfterInterruption,
              !userStopped, !isPlaying else { return }
        let generation = bumpAudioGeneration()
        resumeRetries = 0
        resumeReloadTried = false
        videoParked = false
        parkedQuietSince = nil
        // Bundle 187 (Excel Dec 27, WhatsApp Status): returning
        // to THEMIS is the listener choosing THEMIS again, so
        // resume AT ONCE when no primary audio sounds -- the
        // old 0.6s + 3.5s double-quiet confirm meant ~4s of
        // silence and he tapped play first. An idle WhatsApp
        // session (isOtherAudioPlaying, no primary hint) must
        // not block this. Primary audio still sounding (call /
        // another player) keeps the bounded quiet watch.
        if !primaryOtherAudioIsSounding, !hasLiveCall {
            attemptResume(generation: generation, foreground: true)
        } else {
            scheduleQuietResume(generation: generation,
                                delays: [0.6, 3.5, 9.0])
        }
    }

    /// One bounded resume attempt for an owed interruption.
    /// At most 3 attempts per epoch (activation failure, player
    /// not starting, other audio racing back in) -- the old code
    /// retried setActive/play 24 times over ~1 minute, which is
    /// exactly the fight Excel reported. Other audio sounding at
    /// attempt time is never activated over; it yields to one
    /// more bounded quiet watch inside the same attempt cap.
    private func attemptResume(generation: Int, foreground: Bool = false) {
        guard generation == audioGeneration, resumeAfterInterruption,
              userPlayedThisLaunch, hasTrack, !userStopped else { return }
        guard resumeRetries < 3 else {
            // Cap reached: say so honestly instead of sitting
            // paused with a play icon and no reason (187).
            if !isPlaying {
                lastError = "Couldn't resume — tap play to try again"
                ToastCenter.shared.show(lastError ?? "")
            }
            return
        }
        resumeRetries += 1
        lastAutoResumeAttemptAt = Date()
        // Bundle 187: a parked stream item can be dead by the
        // time the other app finishes (proxy 503 in a bot-wall
        // wave, expired direct URL, item .failed). Playing it
        // again three times never works -- that is "only my
        // downloaded songs play" (local files survive the park,
        // streams do not). Re-resolve on-device once, from the
        // parked position; loadCurrent's failure path shows
        // the honest error if that also fails.
        let queueOnlyError = lastError == "Couldn't load more songs — tap play to try again"
        if !resumeReloadTried, installedTrackId == current?.id,
           player.currentItem == nil
            || player.currentItem?.status == .failed
            || (lastError != nil && !queueOnlyError) {
            resumeReloadTried = true
            resumeAfterInterruption = false
            if position > 1 { pendingResumeAt = max(0, position - 1) }
            retryCount = 0
            midSongRetryCount = 0
            midSongRetrying = false
            PlaybackDiag.bump("resume-reload")
            loadCurrent(autoplay: true)
            return
        }
        // Build 207: only primary audio actually sounding or a
        // live call blocks an attempt. An idle other session
        // (WhatsApp open, nothing playing) is interrupted by our
        // reactivation -- that is the keep-playing behaviour.
        _ = foreground
        if primaryOtherAudioIsSounding || hasLiveCall {
            quietResumeChainActive = false
            scheduleQuietResume(generation: generation,
                                delays: [1.5, 4.0, 10.0])
            return
        }
        guard activateSession() else {
            retryResumeLater(generation: generation)
            return
        }
        // As in resume(): the stall clock froze while the session
        // was away, and a stale lastAdvanceAt would fire a false
        // mid-song retry on the first tick back.
        resetStallClock()
        // Bundle 185: never resurrect an item that is not the
        // current track (switch resolve in flight).
        guard installedTrackId == current?.id else {
            // Item is not the current track (switch resolve in
            // flight or dropped): reload the current track
            // rather than return silent with the resume owed.
            if !resumeReloadTried {
                resumeReloadTried = true
                resumeAfterInterruption = false
                if position > 1 { pendingResumeAt = max(0, position - 1) }
                loadCurrent(autoplay: true)
            }
            return
        }
        player.volume = targetVolume
        player.play()
        isPlaying = player.timeControlStatus == .playing
        isLoading = !isPlaying
        publishNowPlaying(reloadWidget: true)
        // Prove the player actually started. Waiting-to-play
        // (buffering) counts as started -- the stall detector owns
        // a stream that never lands; still paused after 0.7s is a
        // failed attempt and retries inside the cap. The owed flag
        // only clears once playback is confirmed, so foreground
        // return can still re-arm if every attempt misses.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self, generation == self.audioGeneration,
                  !self.userStopped else { return }
            if self.player.rate == 0,
               self.player.timeControlStatus == .paused {
                self.isPlaying = false
                self.isLoading = false
                // Bundle 187: play() on a parked item that will
                // not start = dead stream. One re-resolve beats
                // retrying the same item until the cap.
                if !self.resumeReloadTried, self.resumeRetries >= 2 {
                    self.resumeReloadTried = true
                    self.resumeAfterInterruption = false
                    if self.position > 1 {
                        self.pendingResumeAt = max(0, self.position - 1)
                    }
                    PlaybackDiag.bump("resume-reload")
                    self.loadCurrent(autoplay: true)
                    return
                }
                self.retryResumeLater(generation: generation)
            } else {
                self.resumeAfterInterruption = false
                self.resumeRetries = 0
                self.videoParked = false
                self.parkedQuietSince = nil
                self.interruptionPrimarySince = nil
            }
        }
    }

    private func retryResumeLater(generation: Int) {
        guard resumeRetries < 3 else { return }
        // Small cap, short backoff: 0.7s, then 1.8s. Then yield;
        // foreground return or an explicit tap is the way back.
        let delay = resumeRetries <= 1 ? 0.7 : 1.8
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, generation == self.audioGeneration,
                  !self.userStopped, self.resumeAfterInterruption
            else { return }
            self.attemptResume(generation: generation)
        }
    }

    // MARK: - Recap slideshow preview (build 104)

    /// The Recap slideshow used to playSingle() its top track:
    /// opening a 24-second slideshow REPLACED the listener's
    /// queue with a radio queue seeded from that song, and
    /// closing it left the replacement playing. The preview now
    /// runs on its own AVPlayer: the previous track is paused,
    /// the top track previews from its best part (the hook), and
    /// closing the slideshow -- or advancing past its last card
    /// -- stops the preview and resumes the previous track
    /// exactly where it was. Queue, index, radio context and
    /// saved last-played are never touched.
    /// Who owns the running preview. Bundle 183: a leave path
    /// (tab switch, Now Playing overlay) stops ONLY its own
    /// preview -- Discover leaving must never kill a note/recap
    /// preview, and a stale Discover stop must never kill a
    /// preview another surface started after it.
    enum PreviewOwner { case discover, recap, note, home }
    private var previewOwner: PreviewOwner?
    private var previewPlayer: AVPlayer?
    private var previewToken = 0
    private var previewWasPlaying = false
    private var previewPreviousTrackId: String?
    /// Preview track IS the current track: no second player,
    /// just honour the snapshot (play for the slideshow,
    /// restore the prior play/pause state after).
    private var previewIsCurrentTrack = false
    /// Hold-to-pause on the slideshow holds the preview too.
    private var previewHeld = false
    /// Track currently previewing (Discover rail / note / Recap
    /// UI reads this; nil = no preview owns playback).
    private(set) var previewTrackId: String?
    /// Best-part start of the running preview, so the muted
    /// Discover video layer seeks to the same offset (build 144).
    private(set) var previewStartSeconds: Double = 0
    /// Clip preview (bundle190 song notes): chosen start/duration
    /// (max 30s) and live position, so lyrics under the clip sync.
    private(set) var previewClipDuration: Double? = nil
    private(set) var previewPositionSeconds: Double = 0

    func startRecapPreview(track: Track,
                           owner: PreviewOwner = .recap,
                           clipStart: Double? = nil,
                           clipDuration: Double? = nil) {
        // A preview already running is replaced, never stacked
        // (Discover swipe chain). Its resume snapshot is CARRIED
        // over, not discarded: the previous track is paused by
        // the outgoing preview, so a fresh snapshot would read
        // "was not playing" and leaving Discover would never
        // resume the listener's song.
        let carriedWasPlaying = previewTrackId != nil && previewWasPlaying
        let carriedPreviousId = previewTrackId != nil
            ? previewPreviousTrackId : nil
        stopRecapPreview(resumePrevious: false)
        guard track.isPlayable, let videoId = track.videoId else {
            // Unplayable preview target: hand playback back.
            if carriedWasPlaying, let carriedPreviousId,
               current?.id == carriedPreviousId, !isPlaying {
                resume(fromPreview: true)
            }
            return
        }
        previewToken += 1
        let token = previewToken
        previewOwner = owner
        previewHeld = false
        previewTrackId = track.id
        previewClipDuration = clipDuration.map { min(max($0, 3), 30) }
        previewPositionSeconds = clipStart ?? 0
        previewWasPlaying = carriedWasPlaying || isPlaying || player.rate > 0
        previewPreviousTrackId = carriedPreviousId ?? current?.id
        previewIsCurrentTrack = current?.id == track.id
        if previewIsCurrentTrack {
            if !previewWasPlaying { resume(fromPreview: true) }
            return
        }
        // Pause the previous track before the preview makes a
        // sound. pause() also stops the mid-song retry loop, so
        // nothing restarts the old song under the slideshow.
        if previewWasPlaying || isLoading { pause(fromPreview: true) }
        let quality = isDataSaver ? "low" : "high"
        Task { @MainActor [weak self] in
            guard let self, self.previewToken == token else { return }
            // Bundle 183 (slow Discover preview): the hook-start
            // meta fetch (up to its 2s cap) used to run SERIALLY
            // before the stream resolve even began, so a preview
            // could take meta + resolve + buffer before any
            // sound -- long enough to land after the listener
            // had already left. Hook and resolve now run in
            // parallel; install waits for both, token-checked
            // after every await so a leave during either one
            // still cancels the play.
            let hookTask = Task { @MainActor [weak self] in
                if let clipStart { return max(0, clipStart) }
                return await self?.recapHookStart(track: track,
                                           videoId: videoId) ?? 0
            }
            // Same route order as loadCurrent: local file, a
            // fresh prefetched URL, phone-first resolve with the
            // proxy as safety net, else the proxy. The safety net
            // is 3.5s, not loadCurrent's 10s: a Discover swipe
            // preview that takes longer reads as broken, and the
            // whole Recap slideshow is only ~24s.
            if let local = DownloadStore.shared.localURL(for: track)
                ?? StreamCache.shared.localURL(for: track, wantHigh: !self.isDataSaver) {
                let start = await hookTask.value
                guard self.previewToken == token else { return }
                self.previewStartSeconds = start
                self.installRecapPreview(url: local, headers: nil, start: start, token: token)
                return
            }
            if let cached = self.prefetchedURLs[videoId],
               Self.urlHasFreshExpiry(cached.url) {
                let start = await hookTask.value
                guard self.previewToken == token else { return }
                self.previewStartSeconds = start
                self.installRecapPreview(url: cached.url, headers: cached.headers,
                                         start: start, token: token)
                return
            }
            let proxy = API.audioURL(videoId: videoId, quality: quality)
            guard PlaybackRoute.phoneFirst else {
                let start = await hookTask.value
                guard self.previewToken == token else { return }
                self.previewStartSeconds = start
                if let proxy {
                    self.installRecapPreview(url: proxy, headers: nil, start: start, token: token)
                }
                return
            }
            // Bundle 187: NO 3.5s proxy safety net. Dec 27 the
            // server proxy bot-walled all day (/audio 503 x188,
            // 200 x0); installing it at 3.5s discarded the later
            // direct resolve and Discover previewed silence.
            // Direct first; proxy only after resolve fails.
            final class Installed { var done = false }
            let installed = Installed()
            if let direct = await OnDeviceResolver.resolve(videoId: videoId, quality: quality, title: track.title, artist: track.artist, durationSec: (track.durationMs ?? 0) / 1000) {
                // Remember it for the real queue either way.
                self.prefetchedURLs[videoId] = (direct.url, direct.headers)
                guard self.previewToken == token, !installed.done else { return }
                let start = await hookTask.value
                guard self.previewToken == token, !installed.done else { return }
                installed.done = true
                self.previewStartSeconds = start
                self.installRecapPreview(url: direct.url, headers: direct.headers,
                                         start: start, token: token)
            } else if let proxy, !installed.done {
                let start = await hookTask.value
                guard self.previewToken == token, !installed.done else { return }
                installed.done = true
                self.previewStartSeconds = start
                self.installRecapPreview(url: proxy, headers: nil, start: start, token: token)
            }
        }
    }

    /// Where the preview starts: the best part, not 0:00. The
    /// automix structure the server already measures names the
    /// intro end (where the song proper / first hook lands) and
    /// the last chorus; prefer the intro end, then the chorus,
    /// each only when enough song remains after it for the
    /// slideshow. No structure (or a slow meta fetch -- 2s cap,
    /// the slideshow does not wait on it): a quarter into the
    /// catalogue length, capped, still leaving the tail.
    private func recapHookStart(track: Track, videoId: String) async -> Double {
        let duration = Double(track.durationMs ?? 0) / 1000
        func usable(_ seconds: Double) -> Bool {
            seconds >= 3 && (duration <= 0 || seconds <= duration - 12)
        }
        var meta = autoMixMeta[videoId]
        if meta == nil {
            meta = await withTaskGroup(of: AutoMix.Meta?.self) { group in
                group.addTask { try? await API.shared.automixMeta(videoId: videoId) }
                group.addTask {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first
            }
            if let meta { autoMixMeta[videoId] = meta }
        }
        if let structure = meta?.structure {
            if let introEnd = structure.introEndMs {
                let start = Double(introEnd) / 1000
                if usable(start) { return start }
            }
            if let chorus = structure.lastChorusStartMs {
                let start = Double(chorus) / 1000
                if usable(start) { return start }
            }
        }
        if duration > 40 { return min(duration * 0.25, 45) }
        return 0
    }

    private func installRecapPreview(url: URL, headers: [String: String]?,
                                     start: Double, token: Int) {
        guard previewToken == token else { return }
        let item: AVPlayerItem
        if let headers {
            let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
            item = AVPlayerItem(asset: asset)
        } else {
            item = AVPlayerItem(url: url)
        }
        item.preferredForwardBufferDuration = 10
        let preview = AVPlayer(playerItem: item)
        preview.volume = 1
        previewPlayer = preview
        // Seek to the hook once the item can take it (a seek
        // issued before readyToPlay is dropped, the same trap
        // pendingSeek exists for), then play. Poll, bounded:
        // a wedged item just stays silent and the slideshow
        // still closes cleanly into the resume.
        Task { @MainActor [weak self] in
            var waited = 0.0
            while waited < 15 {
                guard let self, self.previewToken == token,
                      self.previewPlayer === preview else { return }
                if item.status == .readyToPlay { break }
                if item.status == .failed { return }
                try? await Task.sleep(nanoseconds: 200_000_000)
                waited += 0.2
            }
            guard let self, self.previewToken == token,
                  self.previewPlayer === preview,
                  item.status == .readyToPlay else { return }
            if start > 1 {
                _ = await preview.seek(to: CMTime(seconds: start, preferredTimescale: 600),
                                   toleranceBefore: CMTime(seconds: 0.35, preferredTimescale: 600),
                                   toleranceAfter: CMTime(seconds: 0.35, preferredTimescale: 600))
            }
            guard self.previewToken == token, self.previewPlayer === preview,
                  !self.primaryOtherAudioIsSounding else { return }
            self.activateSession()
            if !self.previewHeld { preview.play() }
            // Clip clock: publish position for synced lyrics and
            // stop at clip end (resume previous via stop path).
            while self.previewToken == token,
                  self.previewPlayer === preview {
                let pos = preview.currentTime().seconds
                if pos.isFinite { self.previewPositionSeconds = pos }
                if let dur = self.previewClipDuration,
                   pos >= self.previewStartSeconds + dur {
                    self.stopRecapPreview()
                    return
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    /// Hold-to-pause on the slideshow: hold/release the preview
    /// with the cards. The previous track stays paused either way.
    func setRecapPreviewHeld(_ held: Bool) {
        previewHeld = held
        if previewIsCurrentTrack {
            // The preview is the current track itself: hold
            // pauses it, release restores slideshow playback.
            if held { if isPlaying { pause(fromPreview: true) } }
            else if !isPlaying { resume(fromPreview: true) }
            return
        }
        if held { previewPlayer?.pause() } else { previewPlayer?.play() }
    }

    /// Stop the preview and, unless told otherwise, resume the
    /// previous track where it paused. Idempotent: the X, the
    /// advance-past-the-end and onDisappear can all call it.
    /// Resumes only when the queue still holds the track that
    /// was paused -- if something else started meanwhile, that
    /// choice wins and nothing is restarted under it.
    func stopRecapPreview(resumePrevious: Bool = true,
                          owner: PreviewOwner? = nil) {
        // Owner-scoped stop (bundle 183): Discover leaving
        // stops only a Discover preview. A note/recap preview
        // started after Discover was left is not Discover's
        // to kill, and its resume snapshot stays intact.
        if let owner, previewOwner != owner { return }
        previewToken += 1
        previewOwner = nil
        previewPlayer?.pause()
        previewPlayer?.replaceCurrentItem(with: nil)
        previewPlayer = nil
        previewHeld = false
        let wasPlaying = previewWasPlaying
        let previousId = previewPreviousTrackId
        let wasCurrent = previewIsCurrentTrack
        previewWasPlaying = false
        previewPreviousTrackId = nil
        previewIsCurrentTrack = false
        previewTrackId = nil
        previewStartSeconds = 0
        previewClipDuration = nil
        previewPositionSeconds = 0
        guard resumePrevious else { return }
        if wasCurrent {
            // Restore the snapshot: playing stays playing, a
            // paused track the slideshow woke goes back to rest.
            if !wasPlaying, isPlaying { pause(fromPreview: true) }
            return
        }
        guard wasPlaying, let previousId, current?.id == previousId,
              !isPlaying else { return }
        resume(fromPreview: true)
    }

    /// Note-popup preview: the same best-part preview engine as
    /// the Recap slideshow, under a name that says what it does.
    /// Runs on its own AVPlayer from the hook; the current song
    /// is paused (never replaced) and resumes on stop, and the
    /// queue / index / radio context are never touched.
    func startSongPreview(track: Track,
                          owner: PreviewOwner = .note,
                          clipStart: Double? = nil,
                          clipDuration: Double? = nil) {
        startRecapPreview(track: track, owner: owner,
                          clipStart: clipStart, clipDuration: clipDuration)
    }
    func setSongPreviewHeld(_ held: Bool) { setRecapPreviewHeld(held) }
    func stopSongPreview(owner: PreviewOwner? = nil) {
        stopRecapPreview(owner: owner)
    }


    /// Bundle199 artist spacing (Excel Dec 28, Mk.gee runs):
    /// in a client-built queue (shuffle / recommendations /
    /// artist radio) the same artist must have at least 3 other
    /// songs before they play again. Greedy interchange: take
    /// the earliest remaining song whose artist is clear of the
    /// gap; when every remaining song would break it (a
    /// one-artist list), take the artist idle longest -- best
    /// effort, and no song is ever dropped. Explicit ordered
    /// playback (album/playlist Play, user queue picks, manual
    /// reorder) never passes through here.
    nonisolated static func artistSpaced(_ tracks: [Track],
                                         after history: [Track] = [],
                                         minGap: Int = 3) -> [Track] {
        func artistKey(_ t: Track) -> String {
            t.displayArtist.themisArtist.lowercased()
        }
        var lastPos: [String: Int] = [:]
        for (i, t) in history.enumerated() {
            lastPos[artistKey(t)] = i - history.count
        }
        var remaining = tracks
        var out: [Track] = []
        out.reserveCapacity(tracks.count)
        while !remaining.isEmpty {
            let pos = out.count
            var pick = remaining.firstIndex {
                pos - (lastPos[artistKey($0)] ?? Int.min / 2) > minGap
            }
            if pick == nil {
                // Nothing clears the gap: longest-idle artist
                // first, earliest in the list breaks ties.
                var bestGap = Int.min
                for (i, t) in remaining.enumerated() {
                    let gap = pos - (lastPos[artistKey(t)] ?? Int.min / 2)
                    if gap > bestGap { bestGap = gap; pick = i }
                }
            }
            let track = remaining.remove(at: pick ?? 0)
            lastPos[artistKey(track)] = pos
            out.append(track)
        }
        return out
    }

    func toggleShuffle() {
        isShuffled.toggle()
        if isShuffled {
            originalQueue = queue
            let cur = current
            var rest = queue; if !rest.isEmpty { rest.remove(at: index) }
            rest.shuffle()
            rest = Self.artistSpaced(rest, after: cur.map { [$0] } ?? [])
            queue = (cur.map { [$0] } ?? []) + rest; index = 0
            // Shuffle only reorders what comes next. The song playing
            // now keeps playing — tapping shuffle must never change
            // the track.
        } else if !originalQueue.isEmpty {
            let cur = current; queue = originalQueue; originalQueue = []
            index = cur.flatMap { c in queue.firstIndex { $0.id == c.id } } ?? 0
        }
        publishNowPlaying(reloadWidget: true)
    }
    /// When repeat was last tapped, and on which track. A repeat tap
    /// must NEVER change the current track (Excel: Limerence ->
    /// IGWAGBD on a repeat tap): end-advances landing within the
    /// guard window after the tap are deferred and rechecked, so a
    /// catalogue-cap / safety-net / end-event advance coinciding
    /// with the tap cannot read as the tap changing the song.
    private var lastRepeatTapAt = Date.distantPast
    private var lastRepeatTapTrackId: String?
    private var repeatGuardRecheckPending = false

    func toggleRepeat() {
        // All queues: off -> all (dot) -> one (1 badge) -> off.
        // The tap changes ONLY the mode: never index, queue or track.
        repeatMode = repeatMode == .off ? .all : (repeatMode == .all ? .one : .off)
        lastRepeatTapAt = Date()
        lastRepeatTapTrackId = current?.id
        // ANY repeat tap must stop an advance already running, not
        // only turning repeat-one on: a crossfade triggered before
        // an off->all or one->off tap otherwise finishes seconds
        // later and finishCrossfade moves to the next track -- the
        // tap appears to change the song. cancelCrossfade restores
        // the outgoing volume and stops the incoming player; the
        // track then ends naturally and advanceAfterEnd applies
        // the new mode (replay for repeat-one).
        cancelCrossfade()
        publishNowPlaying(reloadWidget: true)
    }
    func next(explicit: Bool = true) {
        // A listener/DJ/remote Next is an explicit claim and may
        // take audio. The failure-skip advance passes
        // explicit: false -- it is a continuation, and while an
        // interruption resume is owed it must yield (setCurrentItem
        // loads it paused for the quiet watch) instead of stealing
        // back from the app that interrupted us.
        if explicit { claimAudioForExplicitPlay() }
        stopRecapPreview(resumePrevious: false)
        playbackIntent = true
        userStopped = false
        // An explicit skip cancels a queued mid-song retry: the user
        // has moved on, and a retry firing into the new (or restarted)
        // track would drag it back to the old dropout point.
        midSongStallTask?.cancel()
        midSongStallTask = nil
        midSongRetrying = false
        midSongBackoffPending = false
        tailRetryTask?.cancel(); tailRetryTask = nil; tailRetryCount = 0
        advancingFor = nil
        // Repeat-one must never override an explicit Next: remember the
        // track being skipped from, so a late end notification for it
        // cannot replay it (see advanceAfterEnd).
        skippedTrackId = current?.id
        // Day 0: a user Next is a skip signal (or a full listen when
        // past ~85%). Report the outcome, not just a bare play.
        if position > 3 {
            reportCompletion(source: "user")
        } else if let t = current {
            API.shared.markPlayed(t, msPlayed: Int(position * 1000), learnedDurationMs: currentLearnedDurationMs)
        }
        // Shuffle is materialised into `queue` by toggleShuffle
        // (current first, the rest shuffled), so Next is simply
        // the next row -- the same order Up Next shows. The old
        // random pick over the whole queue ignored that order
        // entirely: a press-and-hold reorder while shuffled
        // changed nothing the listener heard, and Next could
        // jump backwards to an already-played song.
        if index + 1 < queue.count {
            index += 1
            loadCurrent(autoplay: true)
            return
        }
        // Repeat-all wraps to the first track instead of fetching more:
        // Next at the end of the queue with repeat-all on should loop,
        // not stall on a slow 3G extendQueue that can return nothing
        // and leave the app sitting at isLoading with no song.
        if repeatMode == .all, !queue.isEmpty {
            index = 0
            loadCurrent(autoplay: true)
            return
        }
        // Repeat-one with no next track replays the current song
        // instead of fetching more: repeat-one means "this song, again".
        if repeatMode == .one {
            position = 0
            resetStallClock()
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            player.play()
            isPlaying = true
            publishNowPlaying(reloadWidget: true)
            return
        }
        guard let seed = current?.videoId else {
            pause()
            return
        }
        isLoading = true
        Task { [weak self] in
            guard let self else { return }
            // Bundle 184: a horizon refill already in flight
            // (restore/load) made extendQueue return false and
            // Next errored "Couldn't load more songs" while the
            // refill landed seconds later (Surplus then played).
            // Retry until a row lands or ~30s pass.
            for _ in 0..<3 {
                await self.extendQueue(from: seed)
                if self.index + 1 < self.queue.count { break }
                guard self.playbackIntent, !self.userStopped else { break }
                try? await Task.sleep(for: .seconds(2))
            }
            // Paused while the refill was in flight: that pause wins.
            guard self.playbackIntent, !self.userStopped else {
                self.isLoading = false
                return
            }
            if self.index + 1 < self.queue.count {
                self.index += 1
                self.loadCurrent(autoplay: true)
            } else {
                // Bundle 182: not pause() -- the user did not
                // ask for silence. Honest stopped state, play
                // icon, tap play retries refill/replays.
                self.isLoading = false
                self.isPlaying = false
                self.playbackIntent = false
                self.lastError = "Couldn't load more songs — tap play to try again"
                self.publishNowPlaying(reloadWidget: true)
            }
        }
    }

    func previous() {
        claimAudioForExplicitPlay()
        stopRecapPreview(resumePrevious: false)
        playbackIntent = true
        userStopped = false
        // As in next(): an explicit navigation cancels a queued
        // mid-song retry (a Previous restart from 0 must not be
        // dragged back to the old dropout point by a late retry).
        midSongStallTask?.cancel()
        midSongStallTask = nil
        midSongRetrying = false
        midSongBackoffPending = false
        tailRetryTask?.cancel(); tailRetryTask = nil; tailRetryCount = 0
        advancingFor = nil
        // A fade in flight when Previous is tapped must die: the user
        // explicitly navigated, and a crossfade that keeps running
        // finishes by advancing to the NEXT track -- the opposite of
        // what was asked -- while its volume ramp leaves this player
        // quiet. (The seek(0) branch below used to leave it running.)
        cancelCrossfade()
        // Mid-track "previous" restarts the song, like every player people
        // already use; before three seconds it moves to the last track.
        if position > 3 {
            seek(0)
            return
        }
        guard index > 0 else {
            seek(0)
            return
        }
        // Same as next(): an explicit Previous beats repeat-one.
        skippedTrackId = current?.id
        if position > 3 {
            reportCompletion(source: "user")
        }
        index -= 1
        loadCurrent(autoplay: true)
    }

    func addToQueue(_ track: Track) {
        guard track.isPlayable, track.id != current?.id else { return }
        let currentId = current?.id
        queue.removeAll { ($0.videoId == track.videoId || $0.id == track.id) && $0.id != currentId }
        if let cur = currentId, let ci = queue.firstIndex(where: { $0.id == cur }) { index = ci }
        queue.append(track)
        userQueuedIds.insert(track.id)
        publishNowPlaying()
        preloadLyricsAroundCurrent()
    }

    func playNext(_ track: Track) {
        guard track.isPlayable else { return }
        // Already playing: there is nothing to queue, and inserting a second
        // copy of the current track put two rows with the same id in the
        // queue, which crashed the app.
        if track.id == current?.id { return }
        // Snapshot the current id before mutating: reading `current` inside
        // the removeAll predicate saw a shifting index as rows were removed.
        let currentId = current?.id
        queue.removeAll { ($0.videoId == track.videoId || $0.id == track.id) && $0.id != currentId }
        if let cur = currentId, let ci = queue.firstIndex(where: { $0.id == cur }) { index = ci }
        if queue.isEmpty {
            play([track])
            return
        }
        // Already up next: do not stack a second copy behind the current one.
        if queue.indices.contains(index + 1), queue[index + 1].id == track.id { return }
        queue.insert(track, at: min(index + 1, queue.count))
        userQueuedIds.insert(track.id)
        publishNowPlaying()
        preloadLyricsAroundCurrent()
    }

    func seek(_ seconds: Double) {
        let limit = catalogueDuration > 2 ? catalogueDuration : duration
        let clamped = max(0, min(seconds, limit > 0 ? limit : seconds))
        position = clamped
        resetStallClock()
        lastAdvancePosition = clamped
        // Day 1: a seek issued while the item is still loading is
        // lost -- AVPlayer drops it and the playhead stays at 0:00
        // while the UI shows the scrubbed position. Hold it and let
        // the readyToPlay handler apply it once the item is ready.
        guard player.currentItem?.status == .readyToPlay else {
            pendingSeek = clamped
            publishNowPlaying(reloadWidget: true)
            return
        }
        pendingSeek = nil
        // Persist the seek target itself (the live playhead has not
        // moved yet, so savePositionOnly would save the old spot).
        if let track = current {
            let d = UserDefaults.standard
            d.set(clamped, forKey: Self.savedPositionKey)
            d.set(track.id, forKey: Self.savedPositionTrackIdKey)
            d.set(Date().timeIntervalSince1970, forKey: Self.savedPositionAtKey)
        }
        // Exact seeking over a stream means waiting on a fresh HTTP range for
        // every drag; a third of a second is inaudible and returns at once.
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600),
                    toleranceBefore: CMTime(seconds: 0.35, preferredTimescale: 600),
                    toleranceAfter: CMTime(seconds: 0.35, preferredTimescale: 600))
        publishNowPlaying(reloadWidget: true)
    }

    /// Bundle203: `preserveQueue` is the Up Next sheet tap --
    /// jumping inside the queue you are looking at must keep
    /// that exact queue (order and rows), never prune/re-seed
    /// it around the tapped artist. Other callers keep the
    /// context-switch behaviour.
    func skip(to track: Track, preserveQueue: Bool = false) {
        // As in next()/previous(): explicit navigation cancels a
        // queued mid-song retry for the old track.
        midSongStallTask?.cancel()
        midSongStallTask = nil
        midSongRetrying = false
        midSongBackoffPending = false
        if position > 3 {
            reportCompletion(source: "user")
        } else if let t = current {
            API.shared.markPlayed(t, msPlayed: Int(position * 1000), learnedDurationMs: currentLearnedDurationMs)
        }
        if !preserveQueue,
           track.artist.lowercased() != current?.artist.lowercased() {
            queueContextGeneration += 1
        }
        if let found = queue.firstIndex(where: { $0.id == track.id }) {
            index = found
            if !preserveQueue { switchQueueContextIfNeeded(to: track) }
            loadCurrent(autoplay: true)
        } else {
            queue.insert(track, at: min(index + 1, queue.count))
            index = min(index + 1, queue.count - 1)
            if !preserveQueue { switchQueueContextIfNeeded(to: track) }
            loadCurrent(autoplay: true)
        }
    }

    /// Up Next tap jumped to a track from a different artist than the
    /// one whose radio is driving the queue (1.17df: LUCKI's radio kept
    /// feeding Up Next after the user tapped a King Krule track inside
    /// it). The tapped track is a new context: the old artist's radio
    /// must not keep inheriting. Clear it and turn the queue into a
    /// radio queue seeded from the tapped track; loadCurrent's tail
    /// re-seeds the upcoming tracks from it. A tap on another track
    /// by the SAME artist keeps the radio running, and playlists /
    /// albums (no radioArtist) are untouched.
    /// Re-gate kept upcoming on a context switch (Tems -> Alex G
    /// leak): append-only refill kept stale non-user picks from the
    /// OLD context ahead of fresh radio, so Me & U + Burning played,
    /// then Alex G, then Tems again. User picks always stay; other
    /// upcoming rows must be same artist or prove same/close genre
    /// family vs the new seed -- else dropped. On a context switch
    /// (strict) an old `gate` verdict proves nothing: it was gated
    /// against the OLD seed, so a gated Alex G would survive into
    /// Tems' queue. On natural reseed (non-strict) gated rows are
    /// the legitimate horizon and stay, else every track change
    /// would thrash the queue.
    private func pruneStaleUpcoming(seed: Track, strict: Bool = false) {
        guard index + 1 < queue.count else { return }
        let close: [String: Set<String>] = [
            "afro": ["r&b", "caribbean"], "r&b": ["afro", "hip hop", "pop"],
            "hip hop": ["r&b"], "pop": ["r&b"], "alternative": ["rock", "folk"],
            "rock": ["alternative", "metal", "punk"], "electronic": ["pop"],
            "jazz": ["r&b", "blues"], "latin": ["pop", "caribbean"],
        ]
        let seedArtist = seed.displayArtist.lowercased()
        let seedFam = seed.genreFamily
        var dropped = 0
        let keptUpcoming = queue[(index + 1)...].filter { t in
            if userQueuedIds.contains(t.id) { return true }
            if t.displayArtist.lowercased() == seedArtist { return true }
            if !strict, !(t.gate ?? "").isEmpty { return true }
            if let sf = seedFam, let tf = t.genreFamily,
               tf == sf || (close[sf] ?? []).contains(tf) { return true }
            dropped += 1
            return false
        }
        if dropped > 0 {
            queue = Array(queue[...index]) + keptUpcoming
            print("[THEMIS-QUEUE] prune stale upcoming dropped=\(dropped) seed=\(seed.displayArtist)")
            publishNowPlaying()
            preloadLyricsAroundCurrent()
        }
    }

    private func switchQueueContextIfNeeded(to track: Track) {
        guard let radio = radioArtist,
              !track.artist.isUnknownArtist,
              track.artist.lowercased() != radio.lowercased() else { return }
        pruneStaleUpcoming(seed: track, strict: true)
        queueContextGeneration += 1
        // The tapped track's artist is the new context: refill
        // follows them, not the old artist and not generic radio.
        radioArtist = track.artist.themisArtist
        isRadioQueue = true
        // Nil, not the tapped track: loadCurrent's tail re-seeds
        // exactly when the playing track differs from the seed,
        // and sets the seed there.
        radioSeedId = nil
    }

    /// Appends fresh tracks to the queue tail. Returns how many were
    /// actually added, so the endless refill knows when the server handed
    /// back nothing new (all duplicates) and must fall back instead of
    /// stopping.
    @discardableResult
    func enqueueNext(_ tracks: [Track], allowBeyondHorizon: Bool = false, seedArtist seedArtistOverride: String? = nil) -> Int {
        // Same song, different upload is the most common duplicate: radio can
        // hand back "Let You Go" after it has just played. Compare on the
        // words, not the video id, so the queue does not repeat itself.
        func key(_ track: Track) -> String {
            let raw = "\(track.title) \(track.artist)".lowercased()
            return raw.filter { $0.isLetter || $0.isNumber }
        }
        var seen = Set(queue.map(key))
        var fresh: [Track] = []
        // Refill guard: a track with no artist identity (empty /
        // Unknown) is how unrelated songs drift into the queue.
        // User picks never come through here (addToQueue/playNext
        // insert directly), so this only rejects recommender rows.
        // Hard queue gate (Excel spec): BPM-close to the current
        // track first, then similar artist; genre same/close or
        // REJECT. A stranger with no server gate verdict, no genre
        // family, or no BPM-close proof never enters -- that is how
        // "SIR PART" by Abukar followed "So Bout It" by QKReign.
        // Server-gated rows carry `gate`; same-artist rows pass;
        // anything else must prove same/close genre AND folded BPM
        // distance <= 12 from the current track.
        let closeFamilies: [String: Set<String>] = [
            "hip hop": ["r&b"], "r&b": ["hip hop", "afro", "pop"],
            "afro": ["r&b", "caribbean"], "caribbean": ["afro", "hip hop"],
            "pop": ["r&b"], "alternative": ["rock", "folk"],
            "rock": ["alternative", "metal", "punk"],
            "metal": ["rock", "punk"], "punk": ["rock", "metal", "alternative"],
            "folk": ["alternative", "country"], "country": ["folk", "rock"],
            "electronic": ["pop"], "jazz": ["r&b", "blues"],
            "blues": ["jazz", "rock", "r&b"], "latin": ["pop", "caribbean"],
            "gospel": ["r&b"], "classical": ["soundtrack"],
            "soundtrack": ["classical"],
        ]
        func foldBpm(_ bpm: Double?) -> Double? {
            guard var b = bpm, b > 0 else { return nil }
            while b < 60 { b *= 2 }
            while b >= 120 { b /= 2 }
            return b
        }
        let seedArtist = (seedArtistOverride ?? radioArtist ?? current?.displayArtist ?? "").lowercased()
        // Belt: the same-artist bypass is only for the LIVE context
        // (pinned radio artist or the track playing now). A captured
        // seed artist from an old context must not wave its rows
        // past the gate into a new queue -- they are strangers here
        // and need a server verdict or genre+BPM vs current.
        let liveArtists = Set([radioArtist, current?.displayArtist, current?.artist]
            .compactMap { $0?.themisArtist.lowercased() })
        let bypassArtist = liveArtists.contains(seedArtist.themisArtist)
            ? seedArtist : (radioArtist ?? current?.displayArtist ?? "").lowercased()
        let seedFamily = current?.genreFamily
        let seedFold = foldBpm(current?.bpm)
        func bpmDistance(_ track: Track) -> Double? {
            guard let f = foldBpm(track.bpm), let sf = seedFold else { return nil }
            return abs(f - sf)
        }
        // Algo 8-15 (context = current/seed track + pinned artist):
        // 8 energy, 9 key, 10 familiar 70/30, 11 context, 12 recent
        // 7d, 13 fatigue, 14 explicit, 15 language/version. Unknown
        // metadata is neutral -- never invented, never a hard gate.
        let recent = recent7d()
        let nowEpoch = Date().timeIntervalSince1970
        func recentSong(_ track: Track) -> Bool {
            if let last = track.lastPlayedAt, nowEpoch - last < 7 * 24 * 3600 {
                return true
            }
            return !(recent[key(track)] ?? []).isEmpty
        }
        func recentArtistCount(_ track: Track) -> Int {
            recent["artist:\(track.displayArtist.lowercased())"]?.count ?? 0
        }
        func isFamiliar(_ track: Track) -> Bool {
            track.displayArtist.lowercased() == seedArtist
                || track.familiar == true
                || (track.playCount ?? 0) > 0
                || recentArtistCount(track) > 0
                || (sessionPositiveArtists[track.displayArtist.lowercased()] ?? 0) > 0
                || queue.prefix(index + 1).contains {
                    $0.displayArtist.lowercased() == track.displayArtist.lowercased()
                }
        }
        let derivativeMarkers = ["sped up", "slowed", "nightcore", "daycore",
            "reverb", "8d audio", "karaoke", "instrumental", "mashup",
            "cover version", "pitched", "chopped", "lo-fi version",
            "lofi version"]
        func isDerivative(_ track: Track) -> Bool {
            let t = track.title.lowercased()
            return derivativeMarkers.contains { t.contains($0) }
        }
        func isSoftDerivative(_ track: Track) -> Bool {
            let t = track.title.lowercased()
            return ["remix", "live version", "(live)", "[live]",
                    "acoustic version"].contains { t.contains($0) }
        }
        let seedDerivative = current.map(isDerivative) ?? false
        let seedSoftDerivative = current.map(isSoftDerivative) ?? false
        func camelotScore(_ a: String?, _ b: String?) -> Double {
            func parse(_ s: String?) -> (Int, Character)? {
                guard let s = s?.trimmingCharacters(in: .whitespaces).uppercased(),
                      let letter = s.last, letter == "A" || letter == "B",
                      let num = Int(s.dropLast()), (1...12).contains(num)
                else { return nil }
                return (num, letter)
            }
            guard let x = parse(a), let y = parse(b) else { return 0 }
            if x == y { return 18 }
            if x.0 == y.0 { return 14 }
            let step = min(abs(x.0 - y.0), 12 - abs(x.0 - y.0))
            return (x.1 == y.1 && step == 1) ? 12 : -10
        }
        func algoScore(_ track: Track) -> Double {
            var score = Double(sessionPositiveArtists[
                track.displayArtist.lowercased()] ?? 0) * 25
            if track.displayArtist.lowercased() == seedArtist { score += 30 }
            if !(track.gate ?? "").isEmpty { score += 8 }
            if let d = bpmDistance(track) { score += max(0, 24 - d * 2) }
            if let se = current?.energy, let ce = track.energy {
                let diff = abs(se - ce)
                score += (1 - diff) * 20
                if diff > 0.45 { score -= 25 }
            }
            score += camelotScore(current?.camelot, track.camelot)
            if current?.camelot == nil, track.camelot == nil,
               let sk = current?.musicalKey, let ck = track.musicalKey,
               !sk.isEmpty, !ck.isEmpty {
                score += sk.lowercased() == ck.lowercased() ? 12 : -4
            }
            if let se = current?.explicit, let ce = track.explicit {
                score += se == ce ? 6 : (se == false ? -30 : -6)
            }
            if let sl = current?.language, let cl = track.language,
               !sl.isEmpty, !cl.isEmpty {
                score += sl.lowercased() == cl.lowercased() ? 14 : -18
            }
            if isSoftDerivative(track), !seedSoftDerivative { score -= 15 }
            if isFamiliar(track) { score += 10 }
            // 13 fatigue: repeated artist in the last 7d sinks.
            score -= Double(max(0, recentArtistCount(track) - 2)) * 8
            return score
        }
        var rejected = 0
        var rejectedRecent = 0
        // Starvation fallback (jutsu dead-end, build 121): an artist
        // with no similar-artist evidence refills ONLY their own
        // catalogue, and when the listener played all of it in the
        // last 7d the recent rule rejected every row -- refill added
        // zero forever and the track ended with nowhere to advance.
        // Same-artist recent rows are collected here and admitted
        // ONLY when nothing else survived and the queue is about to
        // run out. Strangers and derivative mismatches never relax.
        var starvation: [Track] = []
        for track in tracks where track.isPlayable && !track.artist.isUnknownArtist && !HiddenSongs.isHidden(track) {
            let sameArtist = !bypassArtist.isEmpty
                && track.displayArtist.lowercased() == bypassArtist
            let serverGated = !(track.gate ?? "").isEmpty
            let genreOK = seedFamily != nil && track.genreFamily != nil
                && (track.genreFamily == seedFamily
                    || (closeFamilies[seedFamily!] ?? []).contains(track.genreFamily!))
            let bpmClose = (bpmDistance(track) ?? .infinity) <= 12
            guard sameArtist || serverGated || (genreOK && bpmClose) else {
                rejected += 1
                // Bundle 182 starvation pool, rank 2: same genre
                // family without BPM proof. Admitted ONLY when
                // nothing gated survived and upcoming <= 1 (see
                // admission below) -- honest same-scene fallback,
                // never a stranger, never unknown artist (the
                // loop already filters those), never derivative.
                if genreOK, track.id != current?.id,
                   !(isDerivative(track) && !seedDerivative) {
                    starvation.append(track)
                }
                continue
            }
            // 12: same song played in the last 7d never refills.
            // 15: derivative version never refills a normal seed.
            // 8: extreme energy jump, different artist, rejects.
            // 13: artist heard 8+ times in 7d is fatigued out,
            // unless it is the pinned context artist.
            if recentSong(track) {
                rejectedRecent += 1
                if sameArtist, track.id != current?.id,
                   !(isDerivative(track) && !seedDerivative) {
                    starvation.append(track)
                }
                continue
            }
            if isDerivative(track), !seedDerivative { rejected += 1; continue }
            if !sameArtist, let se = current?.energy, let ce = track.energy,
               abs(se - ce) > 0.6 { rejected += 1; continue }
            if !sameArtist, recentArtistCount(track) >= 8 {
                rejected += 1; continue
            }
            let k = key(track)
            if seen.contains(k) { continue }
            if sessionSkippedKeys.contains(k) { continue }
            if (sessionSkippedArtists[track.displayArtist.lowercased()] ?? 0) >= 2,
               track.displayArtist.lowercased() != seedArtist { continue }
            seen.insert(k)
            fresh.append(track)
        }
        if fresh.isEmpty, upcomingCount <= 1, !starvation.isEmpty {
            // Bundle 182: dedupe against current + UPCOMING only.
            // `seen` holds the whole queue including played rows;
            // when the artist's catalogue is exhausted the only
            // honest refill IS a played same-artist/genre song,
            // and blocking it guaranteed the empty queue.
            let liveKeys = Set(queue.dropFirst(index).map(key))
            var liveSeen = liveKeys
            for track in starvation {
                let k = key(track)
                if liveSeen.contains(k) || sessionSkippedKeys.contains(k) { continue }
                liveSeen.insert(k)
                fresh.append(track)
                if fresh.count >= 10 { break }
            }
            if !fresh.isEmpty {
                print("[THEMIS-QUEUE] starvation fallback admitted=\(fresh.count) same-artist/genre context=\(radioArtist ?? "none")")
            }
        }
        // Rank by algo score; server order breaks ties (stable).
        fresh = fresh.enumerated().sorted { a, b in
            let sa = algoScore(a.element), sb = algoScore(b.element)
            return sa == sb ? a.offset < b.offset : sa > sb
        }.map(\.element)
        if rejected > 0 || rejectedRecent > 0 {
            print("[THEMIS-QUEUE] gate rejected=\(rejected) recent7d=\(rejectedRecent) context=\(radioArtist ?? "none")")
        }
        guard !fresh.isEmpty else { return 0 }
        // Horizon 10, append only. Diversity cap: max 3 per artist
        // in the upcoming horizon.
        var artistCounts: [String: Int] = [:]
        for t in queue.dropFirst(index + 1).prefix(10) {
            artistCounts[t.displayArtist.lowercased(), default: 0] += 1
        }
        // Bundle 182: at an empty upcoming the 3-per-artist cap
        // must not re-starve a same-artist-only refill.
        let perArtistCap = upcomingCount == 0 ? 10 : 3
        fresh = fresh.filter { t in
            let a = t.displayArtist.lowercased()
            if (artistCounts[a] ?? 0) >= perArtistCap { return false }
            artistCounts[a, default: 0] += 1
            return true
        }
        let upcoming = upcomingCount
        let room = allowBeyondHorizon ? max(3, 10 - upcoming) : max(0, 10 - upcoming)
        // 10 familiar 70/30 across the whole horizon: count what is
        // already upcoming, then fill this batch to land at ~70%
        // familiar / 30% discovery. A short bucket fills from the
        // other -- the queue never starves for the ratio.
        let upcomingTracks = Array(queue.dropFirst(index + 1).prefix(10))
        let alreadyFamiliar = upcomingTracks.filter(isFamiliar).count
        let desiredFamiliar = Int((Double(upcoming + room) * 0.7).rounded())
        let familiarTarget = min(room, max(0, desiredFamiliar - alreadyFamiliar))
        var familiarPool = fresh.filter(isFamiliar)
        var discoveryPool = fresh.filter { !isFamiliar($0) }
        var pickedFamiliar: [Track] = []
        var pickedDiscovery: [Track] = []
        while pickedFamiliar.count < familiarTarget, !familiarPool.isEmpty {
            pickedFamiliar.append(familiarPool.removeFirst())
        }
        while pickedFamiliar.count + pickedDiscovery.count < room,
              !discoveryPool.isEmpty {
            pickedDiscovery.append(discoveryPool.removeFirst())
        }
        while pickedFamiliar.count + pickedDiscovery.count < room,
              !familiarPool.isEmpty {
            pickedFamiliar.append(familiarPool.removeFirst())
        }
        // Interleave F,F,D so discovery is spread, not dumped last.
        var interleaved: [Track] = []
        var fi = 0, di = 0
        while fi < pickedFamiliar.count || di < pickedDiscovery.count {
            for _ in 0..<2 where fi < pickedFamiliar.count {
                interleaved.append(pickedFamiliar[fi]); fi += 1
            }
            if di < pickedDiscovery.count {
                interleaved.append(pickedDiscovery[di]); di += 1
            }
        }
        // Bundle199: interchange the refill so no artist repeats
        // inside 3 other songs, counting the queue tail it
        // appends to. Existing upcoming order is untouched.
        fresh = Self.artistSpaced(interleaved, after: queue)
        print("[THEMIS-QUEUE] familiar70/30 familiar=\(pickedFamiliar.count) discovery=\(pickedDiscovery.count) room=\(room)")
        guard !fresh.isEmpty else { return 0 }
        queue.append(contentsOf: fresh)
        // Ended-at-tail recovery: the track already finished and
        // advanceAfterEnd found no next (refill starved then), but
        // this append just created one while playback intent is
        // still on. Advance now instead of sitting on the finished
        // track until the user taps. advancingFor excludes the
        // extendQueue path, which advances itself after the await.
        if !isPlaying, playbackIntent, !userStopped,
           duration > 5, position >= duration - 2,
           advancingFor != current?.id, index + 1 < queue.count {
            advanceAfterEnd(endedTrackId: current?.id)
        }
        // A refill can be what creates "next" (queue was down to
        // the current track): warm its lyrics with the append.
        preloadLyricsAroundCurrent()
        // Sequence proof in the log: what refill actually queued,
        // in order, against the artist context it must stay with.
        print("[THEMIS-QUEUE] context=\(radioArtist ?? "none") "
            + "added=[\(fresh.prefix(8).map { "\($0.displayTitle) — \($0.displayArtist)" }.joined(separator: " | "))]")
        return fresh.count
    }


    // MARK: - Crossfade

    private func cancelCrossfade() {
        guard isCrossfading else { return }
        crossfadeTask?.cancel()
        crossfadeTask = nil
        isCrossfading = false
        LiveAudio.shared.djActive = false
        player.rate = isPlaying ? Float(playbackRate) : player.rate
        idlePlayer.pause()
        player.volume = targetVolume
    }

    private func outgoingDurationForFade() -> Double {
        let itemDuration = player.currentItem?.duration.seconds ?? 0
        if itemDuration.isFinite, itemDuration > 0 { return itemDuration }
        return duration
    }

    private func beginCrossfade() {
        // Repeat-one never crossfades: the track must replay at its end,
        // not hand over to the next track. The tick also guards this, but
        // the fade must not be startable from anywhere with repeat-one on.
        guard !isCrossfading, repeatMode != .one, index + 1 < queue.count else { return }
        let nextTrack = queue[index + 1]
        guard let vid = nextTrack.videoId else { return }
        // The dur-30 prefetch already resolved the next track's direct
        // URL (with the headers it needs), so use it when it is there —
        // the server proxy is slower to start and the fade would be
        // over before the next song is audible. Fall back to the proxy.
        let direct = prefetchedURLs[vid]
        // Build 156: phone-first never crossfades into /audio; no
        // direct URL means no fade, the track ends naturally and
        // loadCurrent device-resolves the next one.
        let proxy = (direct == nil && !PlaybackRoute.phoneFirst)
            ? API.audioURL(videoId: vid) : nil
        guard direct != nil || proxy != nil else { return }
        let audioEnd = outgoingDurationForFade()
        let fade = effectiveFadeSeconds(audioEnd: audioEnd)
        guard fade > 0 else { return }
        isCrossfading = true
        print("[THEMIS-MIX] AutoMix blend start fade=\(fade)s dj=\(autoMixOn)")
        let outgoing = player
        let incoming = idlePlayer
        let dj = autoMixOn
        let speedTarget = dj ? AutoMix.speedRatio(cur: currentAutoMixMeta, next: nextAutoMixMeta) : 1
        let plan = dj ? autoMixPlan?.startingAt(Int64(position * 1000)) : nil
        let startVolume = manualVolume ?? loudnessFactor
        // Bundle195 same-album guard (Metrolist/SimpMusic keep-
        // albums-continuous): album-sequenced tracks hard-cut.
        if dj, let a = current?.album, let b = nextTrack.album,
           !a.isEmpty, a == b { return }
        // Incoming loudness during fade, not only after.
        let incomingVolume = manualVolume ?? loudnessCache[nextTrack.videoId ?? ""] ?? startVolume
        incoming.volume = 0
        // The dur-30 warm-up already put this track's item on the idle
        // player and let it buffer. Use it when it matches; only build
        // a fresh item when the queue moved on (user skipped).
        // (du/152, Claude) A prebuffered item with status == .failed is
        // not usable: fading into it swaps in an item that never loaded,
        // and a failed-at-load item posts no FailedToPlayToEndTime, so
        // neither observer fires and the UI freezes. Treat it as no
        // prebuffer.
        let usePrebuffered = prebufferedVid == vid && incoming.currentItem != nil && incoming.currentItem?.status != .failed
        if !usePrebuffered {
            if let direct {
                let asset = AVURLAsset(url: direct.url, options: ["AVURLAssetHTTPHeaderFieldsKey": direct.headers])
                let freshItem = AVPlayerItem(asset: asset)
                incoming.replaceCurrentItem(with: freshItem)
                AudioTap.attach(to: freshItem, on: incoming)
            } else if let proxy {
                let freshItem = AVPlayerItem(url: proxy)
                incoming.replaceCurrentItem(with: freshItem)
                AudioTap.attach(to: freshItem, on: incoming)
            }
            prebufferedVid = nil
        }
        crossfadeTask = Task { @MainActor in
            // A fresh item has no buffer yet. Wait for it to be ready
            // and likely to keep up (up to 4s) before playing, so it
            // does not start on a sliver, play 1s, then go mute for
            // 2-3s. A pre-buffered item is already there, so this
            // returns at once.
            if !usePrebuffered {
                let deadline = Date().addingTimeInterval(4)
                while Date() < deadline {
                    if let item = incoming.currentItem,
                       item.status == .readyToPlay,
                       item.isPlaybackLikelyToKeepUp {
                        break
                    }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    if Task.isCancelled { return }
                }
            }
            if Task.isCancelled { return }
            // (dt/150) Do NOT fade to silence on an unready incoming item.
            // If the next track still cannot keep up after the wait, abort
            // the fade: restore the outgoing volume and let the track end
            // naturally. advanceAfterEnd then loads the next track from
            // its prefetched/proxy URL. Fading anyway is what produced
            // the "faint sound fading down, then ~30s of silence".
            if !usePrebuffered,
               !(incoming.currentItem?.status == .readyToPlay && incoming.currentItem?.isPlaybackLikelyToKeepUp == true) {
                isCrossfading = false
                outgoing.volume = Float(startVolume)
                incoming.pause()
                // (du/152, Claude) If the outgoing item already reached
                // its end while we waited, the end event was swallowed
                // by the advanceAfterEnd guard above — advance now
                // instead of sitting on the finished track.
                let outDur = outgoing.currentItem?.duration.seconds ?? 0
                let outPos = outgoing.currentTime().seconds
                if outDur.isFinite, outDur > 5, outPos >= outDur - 1.5 {
                    self.advanceAfterEnd(endedTrackId: self.current?.id)
                }
                return
            }
            if let plan, plan.incomingStartMs > 0 {
                await incoming.seek(to: CMTime(seconds: Double(plan.incomingStartMs) / 1000,
                                               preferredTimescale: 600))
            }
            if dj {
                LiveAudio.shared.djOutgoingHash = ObjectIdentifier(outgoing).hashValue
                LiveAudio.shared.lpfCutoffHz = AutoMix.lpfStartHz
                LiveAudio.shared.hpfCutoffHz = AutoMix.hpfStartHz
                LiveAudio.shared.djActive = true
            }
            incoming.play()
            let steps = max(20, Int(fade * 4))
            for i in 1...steps {
                try? await Task.sleep(nanoseconds: UInt64(fade * 1_000_000_000 / Double(steps)))
                if Task.isCancelled { break }
                let k = Double(i) / Double(steps)
                if dj {
                    // SimpMusic DJ sigmoid: both near full at the
                    // ends, steep swap in the middle.
                    // Bundle195 equal-power cos/sin (theirs):
                    // sigmoid dipped both to 0.5 mid-fade.
                    let curve = AutoMix.sigmoid(Float(k))
                    outgoing.volume = startVolume * Float(cos(Double(k) * .pi / 2))
                    incoming.volume = incomingVolume * Float(sin(Double(k) * .pi / 2))
                    LiveAudio.shared.lpfCutoffHz = AutoMix.exponentialInterpolate(
                        start: AutoMix.lpfStartHz, end: AutoMix.lpfEndHz, t: curve)
                    LiveAudio.shared.hpfCutoffHz = AutoMix.exponentialInterpolate(
                        start: AutoMix.hpfStartHz, end: AutoMix.hpfEndHz, t: curve)
                    // Tempo-match the outgoing track (pitch kept
                    // by timeDomain; key pitch ratio is computed
                    // in AutoMix but AVPlayer cannot shift pitch
                    // independently of rate).
                    outgoing.rate = Float(self.playbackRate)
                        * AutoMix.rampedRatio(target: speedTarget, progress: Float(k))
                } else {
                    outgoing.volume = startVolume * Float(cos(k * .pi / 2))
                    incoming.volume = incomingVolume * Float(sin(k * .pi / 2))
                }
            }
            if Task.isCancelled { return }
            self.finishCrossfade(outgoing: outgoing, incoming: incoming, nextTrack: nextTrack, startVolume: startVolume)
        }
    }

    private func finishCrossfade(outgoing: AVPlayer, incoming: AVPlayer, nextTrack: Track, startVolume: Float) {
        crossfadeTask = nil
        LiveAudio.shared.djActive = false
        outgoing.rate = Float(playbackRate)
        guard isCrossfading else { return }
        // REPEAT-ONE (1.17de): the fade was triggered before repeat-one
        // was turned on, so it must not complete the advance. Abandon it:
        // restore the outgoing player's volume, stop the incoming, and
        // return WITHOUT advancing -- the outgoing track then ends
        // naturally and advanceAfterEnd's repeat-one branch replays it.
        // (The fade's volume ramp already ran, so without the restore
        // the replay would come back quiet.)
        if repeatMode == .one {
            isCrossfading = false
            outgoing.volume = Float(startVolume)
            incoming.pause()
            player.volume = Float(startVolume)
            return
        }
        isCrossfading = false
        prebufferedVid = nil
        if let finished = current {
            API.shared.markPlayed(finished, msPlayed: Int(displayDuration * 1000), learnedDurationMs: currentLearnedDurationMs)
            reportCompletion(source: "natural_end")
        }
        index += 1
        outgoing.pause()
        outgoing.volume = Float(startVolume)
        activeIsA.toggle()
        installTimeObserver()
        player.volume = Float(startVolume)
        // The next track is already playing on the new active player; only
        // the state around it needs updating, not a fresh load.
        // Catalogue only (build 90): a missing catalogue means
        // duration stays 0 until the server refresh lands; the
        // stream length is never promoted to catalogue.
        catalogueDuration = (nextTrack.durationMs ?? 0) > 2000
            ? Double(nextTrack.durationMs ?? 0) / 1000 : 0
        duration = catalogueDuration
        // (FIX 7) Same rule as loadCurrent: the prefetched row may hold a
        // length the server has corrected.
        refreshDurationFromServer(for: nextTrack)
        // (du/151) The incoming has been playing since the fade began,
        // so its playhead is ~fade seconds in. Resetting position to 0
        // made the bar say 0:00 while the song was already seconds in
        // (the "starts mid-song" report). Take the real playhead.
        let incomingTime = incoming.currentTime().seconds
        position = incomingTime.isFinite && incomingTime > 0
            ? (catalogueDuration > 2 ? min(incomingTime, catalogueDuration) : incomingTime) : 0
        resetStallClock()
        advancingFor = nil
        prefetchedFor = nil
        isPlaying = true
        isLoading = false
        applyLoudness(for: nextTrack)
        loadArtwork(for: nextTrack)
        // Build 172: a crossfade advance never called
        // loadAnimatedArtwork (the old comment claimed
        // setCurrentItem did; it does not), so crossfaded tracks
        // kept/cleared the previous track's animated state by
        // accident. Load it here; same-album known art installs
        // synchronously inside.
        loadGeneration += 1
        cancelColdLosers()
        loadStartedAt = Date()
        endFrozenSince = nil; endFrozenTrackId = nil
        loadAnimatedArtwork(for: nextTrack)
        publishNowPlaying(reloadWidget: true)
        saveLastPlayed()
        warmPreviousTrack()
        prepareNextTwo()
        if index + 1 < queue.count, let nid = queue[index + 1].videoId {
            // Warm up the next track's direct URL now, not only at
            // dur-30: if the user skips before then, the next song
            // starts at once instead of paying a cold resolve gap.
            if prefetchedURLs[nid] == nil {
                let nextTrack = queue[index + 1]
                Task {
                    if let resolved = await OnDeviceResolver.resolve(videoId: nid, quality: self.isDataSaver ? "low" : "high", title: nextTrack.title, artist: nextTrack.artist, durationSec: (nextTrack.durationMs ?? 0) / 1000) {
                        self.prefetchedURLs[nid] = (resolved.url, resolved.headers)
                    }
                }
            }
        }
    }

    /// Warm the PREVIOUS track the same way the next one is warmed
    /// (URL + server file + direct URL), so tapping Previous starts at
    /// once instead of paying a cold resolve. Called on every track
    /// load and after every crossfade. No audio pre-buffer: the one idle
    /// player belongs to the next track / crossfade.
    private func warmPreviousTrack() {
        guard index > 0,
              let pid = queue[index - 1].videoId,
              !DownloadStore.shared.isDownloaded(pid) else { return }
        // Build 156: no proxy URL seeded into prefetchedURLs and
        // no server prepare for the previous track (prepare is
        // next-2 only). A seeded proxy made loadCurrent skip the
        // phone-first resolve and play /audio straight into a
        // 502 wave. Only the device-resolved direct URL is cached.
        // Resolve the direct URL in the background (a URL only, no
        // audio bytes), so a tap can start from it at once.
        let previousTrack = queue[index - 1]
        Task {
            if let resolved = await OnDeviceResolver.resolve(videoId: pid, quality: self.isDataSaver ? "low" : "high", title: previousTrack.title, artist: previousTrack.artist, durationSec: (previousTrack.durationMs ?? 0) / 1000) {
                guard self.index > 0, self.queue[self.index - 1].videoId == pid else { return }
                self.prefetchedURLs[pid] = (resolved.url, resolved.headers)
            }
        }
    }

    /// Load the current track. `preferProxy` skips the on-device
    /// YouTube resolve and plays the server proxy URL straight away --
    /// the server already has the audio cached from the last play, so
    /// a reopened app resumes immediately instead of waiting on a
    /// slow 3G resolve.
    private func loadCurrent(autoplay: Bool, startSeconds: Double = 0) {
        let autoplay = autoplay && userPlayedThisLaunch
        playbackIntent = autoplay
        // A loaded song owns a lockscreen session again, paused
        // preload included (build200 fullscreen paused art).
        nowPlayingSessionCleared = false
        loadStartedAt = Date()
        // Build 172: one load generation owns every async path for
        // this load; the previous load's resolve/watch/recover are
        // cancelled losers, never late installers.
        loadGeneration += 1
        let generation = loadGeneration
        cancelColdLosers()
        endFrozenSince = nil; endFrozenTrackId = nil
        cancelCrossfade()
        // DESYNC FIX: stop the old audio the moment a new track is chosen.
        // The async resolve Task below guards on `timeControlStatus !=
        // .playing` (so a late resolve never overrides a proxy that already
        // started). While the old song is still playing that guard is
        // false, so the new track's setCurrentItem never ran -- the UI
        // showed the new song while the old audio kept playing. Pausing
        // both players up front makes the guard pass and the old song stop.
        // GAPLESS (build217): the next track was prebuffered on the
        // idle player during the previous song. If this load is that
        // track and its item is ready, keep it: clearing both players
        // here threw the buffer away and every advance paid a cold
        // resolve = short silence at track start. Match the EFFECTIVE
        // id (winning-upload override), same as the load below.
        let gaplessItem: AVPlayerItem? = (autoplay && startSeconds == 0
            && prebufferedVid != nil
            && prebufferedVid == (current.flatMap { winningUploads[$0.id] } ?? current?.videoId)
            && idlePlayer.currentItem?.status == .readyToPlay)
            ? idlePlayer.currentItem : nil
        player.pause()
        if gaplessItem == nil { idlePlayer.pause() }
        // Bundle 185 switch fix (DeMarco kept playing under
        // Otherside): pausing left the OLD item installed while
        // the new track resolved. Any watchdog/remote/resume
        // play() then resurrected old audio under the new title,
        // and the resolve completion saw .playing and discarded
        // the new track. Clear both items now: nothing old can
        // sound, resume() joins the in-flight resolve instead.
        player.replaceCurrentItem(with: nil)
        if gaplessItem == nil {
            idlePlayer.replaceCurrentItem(with: nil)
            prebufferedVid = nil
        }
        installedTrackId = nil
        isPlaying = false
        // LOCKSCREEN ART: drop the previous track's cover and animation
        // now, so the lock screen never shows the wrong song's sleeve
        // under the new title while the new cover loads on 3G. The new
        // cover replaces it when loadArtwork finishes.
        lastArtwork = nil
        lastArtworkTrackId = nil
        // Bundle 185 instant art: seed from any cached size of
        // THIS track's cover (row 240 / fallback 480 / thumb)
        // synchronously, so player/miniplayer/lockscreen never
        // show the letter placeholder when row art was on
        // screen. HD upgrade lands via loadArtwork below.
        if let cur = current {
            for candidate in [cur.artURL(size: 240), cur.artURL(size: 480),
                              cur.artURL(size: 768)] + cur.artFallbacks {
                if let hit = ImageStore.shared.cachedImage(for: candidate) {
                    lastArtwork = hit
                    lastArtworkTrackId = cur.id
                    break
                }
            }
        }
        // Build 172: same album = same animated asset. Keeping the
        // known objects installed across the track change is what
        // makes the lock screen deterministic per album instead of
        // card/fullscreen/card by fetch race. A different album
        // still clears at once (no wrong sleeve under a new title).
        if #available(iOS 26.0, *),
           current.map({ Self.animatedAlbumKey(for: $0) }) != animatedAlbumKey {
            clearStaleAnimatedArtwork()
        }
        guard let track = current else { return }
        // Day 1 build 2: prefer a remembered winning upload. When an
        // alternate copy won for this track before, go straight to it
        // instead of re-trying the dead primary and failing first.
        guard let videoId = winningUploads[track.id] ?? track.videoId else {
            // A track with no audio id can never play: move on instead of
            // sitting silent on it, exactly like the web's next() does.
            Task { @MainActor in self.advancePastUnplayable() }
            return
        }
        // A downloaded track plays from disk: no CDN, no resolve, no
        // network. (1.17ds) The stream cache counts too: a song
        // streamed recently plays from its cached file. Lookup is by
        // track first (a download/stream cached under an older video id
        // still counts when the catalogue swapped the id), then by
        // video id.
        let localFile = DownloadStore.shared.localURL(for: track)
            ?? StreamCache.shared.localURL(for: track, wantHigh: !isDataSaver)
        let serverURL = localFile == nil ? API.audioURL(videoId: videoId, quality: isDataSaver ? "low" : "high") : nil
        guard localFile != nil || serverURL != nil else {
            // No playable URL can be built for this track at all: move on
            // instead of sitting silent on it (same as the no-videoId
            // guard above). API.audioURL only returns nil if the URL
            // itself cannot be built, so this is defensive -- but a bare
            // return here used to leave the player at isLoading with no
            // item and no audio.
            Task { @MainActor in self.advancePastUnplayable() }
            return
        }
        if retryTrackId != track.id {
            retryTrackId = track.id
            retryCount = 0
            pendingResumeAt = nil
            pendingSeek = nil
            // A new track starts its own stall history: retries
            // queued for the old track must never fire into this
            // one, and the old track's attempts do not count here.
            midSongRetryCount = 0
            midSongStallPosition = 0
            midSongRetrying = false
            midSongBackoffPending = false
            midSongStallTask?.cancel()
            midSongStallTask = nil
        }
        lastError = nil
        advancingFor = nil
        completionReportedFor = nil
        isLoading = true
        // A reload of the current track (failure retry, resume after a
        // failure) keeps the known duration and position displayed while
        // the fresh URL loads -- resetting them to 0:00 here was the
        // pause/resume bug. Only a genuine new track resets them.
        // (Launch restores set pendingRestorePosition; failure retries
        // set pendingResumeAt; a new track sets neither --
        // pendingResumeAt is nilled in the retryTrackId block above for
        // a new track id.)
        let keepPosition = position
        let keepDuration = duration
        let keepCatalogueDuration = catalogueDuration
        position = 0
        resetStallClock()
        // Catalogue duration is locked: never measure the stream,
        // never fall back to a learned length (build 90).
        if let ms = track.durationMs, ms > 2000 {
            duration = Double(ms) / 1000
            catalogueDuration = duration
        } else {
            duration = 0
            catalogueDuration = 0
        }
        if pendingRestorePosition != nil || pendingResumeAt != nil {
            position = keepPosition
            duration = keepDuration
            catalogueDuration = keepCatalogueDuration
        }
        // Discover hook start: hold the seek for THIS track's item.
        // Seeking right after play() hit the old ready item and the
        // new song started at 0; pendingSeek lands on readyToPlay.
        if startSeconds > 0 {
            pendingSeek = startSeconds
            position = startSeconds
        }
        // (FIX 7) The row this play came from may be a cached copy (the
        // saved queue, the Home shelves, a Library payload) carrying a
        // length the server has since corrected: "90 Pc Nugget" still
        // read 3:21 and capped the song there while the audio was 16:44.
        // Re-read just this track's metadata and let the server win --
        // cached rows are not refetched wholesale, so Library stays fast.
        refreshDurationFromServer(for: track)
        loudnessFactor = 1
        fadeTask?.cancel(); fadeTask = nil
        player.volume = 1
        // The item needs a URL. A downloaded file plays at once. Otherwise
        // resolve on the phone first (SimpMusic-style: the link belongs to
        // the phone, so Google accepts it) and fall back to the server
        // proxy when the on-device resolve fails.
        // (1.17ds) Stream cache: fetch the proxy file in the
        // background while this track plays, so the next play is local.
        // Fire and forget -- playback never waits on it, and a failed
        // fetch just means the next play streams again.
        // Day 1: when phone-first is on, the phone is the resolver
        // and the server proxy is only a fallback -- downloading the
        // proxy file in the background burns server bandwidth and can
        // stall behind the bot wave. Only pre-cache via the proxy
        // when the proxy is the primary route.
        if !PlaybackRoute.phoneFirst, localFile == nil, let serverURL {
            Task { await StreamCache.shared.store(track: track, sourceURL: serverURL) }
        }
        if autoplay {
            // Build 172: activate BEFORE the resolve on an explicit
            // tap (or when nothing else is sounding), not only when
            // the item lands minutes later; setCurrentItem
            // re-asserts on ready. A continuation over sounding
            // other audio does not steal here.
            if explicitClaimIsFresh || !primaryOtherAudioIsSounding {
                activateSession()
            }
            beginColdDeadline(track: track, videoId: videoId,
                              quality: isDataSaver ? "low" : "high",
                              generation: generation)
        }
        if let gaplessItem, localFile == nil {
            // Swap decks: prebuffered item becomes active and
            // plays at once, no resolve, no first-byte wait.
            // Mirror setCurrentItem's install state: prebufferIdle
            // parked the idle deck at volume 0 with default buffer
            // and pitch settings.
            youTubeSignInSuggested = false
            prebufferedVid = nil
            activeIsA.toggle()
            installTimeObserver()
            gaplessItem.preferredForwardBufferDuration = 10
            gaplessItem.audioTimePitchAlgorithm = .timeDomain
            player.defaultRate = Float(playbackRate)
            player.volume = 1
            installedTrackId = track.id
            skippedTrackId = nil
            observe(gaplessItem)
            PlaybackDiag.bump("gapless-prebuffer-hit")
            beginPlaybackAfterInstall(autoplay: autoplay)
        } else if let localFile {
            // Local file wins over the prebuffer: drop the kept
            // idle item so it can never sound stale later.
            if gaplessItem != nil {
                idlePlayer.pause()
                idlePlayer.replaceCurrentItem(with: nil)
                prebufferedVid = nil
            }
            setCurrentItem(url: localFile, track: track, autoplay: autoplay)
        } else {
            let quality = isDataSaver ? "low" : "high"
            let trackId = track.id
            // Reopen from the cached playable URL: the proxy URL saved
            // to disk when this track started (saveLastPlayed), so a
            // force-close/reopen plays it at once with no re-resolve
            // and no on-device resolve task is even started. A dead
            // cached URL (stale token) fails fast; the watchdog below
            // falls back to the proxy instead of stalling.
            // Day 1: a saved direct URL with <60 min left is dead
            // on arrival (the Flo Milli symptom). A proxy URL has no
            // expire param and is always reusable.
            if let cachedURL = cachedPlayURL, cachedPlayVideoId == videoId,
               Self.urlHasFreshExpiry(cachedURL, minMinutes: 10) {
                let cachedHeaders = cachedPlayHeaders
                cachedPlayURL = nil
                cachedPlayVideoId = nil
                cachedPlayHeaders = nil
                // Bundle191: build185 exact cached install + cold
                // direct race (186-190 direct-first/bot-wall/fresh-
                // tap proxy changes removed on Excel's override).
                setCurrentItem(url: cachedURL, track: track, autoplay: autoplay,
                               headers: cachedHeaders)
                if cachedHeaders != nil {
                    scheduleStreamCache(track: track, url: cachedURL,
                                        headers: cachedHeaders, quality: quality)
                } else if PlaybackRoute.phoneFirst {
                    // Bundle 185: cached item is the PROXY (legacy
                    // save / direct expired). Race a phone resolve
                    // behind the paused preload; if it lands before
                    // audio is playing, swap to direct at the same
                    // position. Tap no longer waits on VPS first byte.
                    raceDirectBehindPreload(videoId: videoId, track: track,
                                            quality: quality,
                                            generation: generation)
                }
                // Build 156: no timed proxy fallback behind a cached
                // URL. If it fails, handleFailure device-resolves
                // direct at once, else skips with a toast -- never
                // another /audio retry.
            } else if let cached = prefetchedURLs[videoId], Self.urlHasFreshExpiry(cached.url) {
                // A URL resolved ahead of time (dur-30 prefetch) starts at
                // once -- no on-device resolve gap between tracks.
                prefetchedURLs.removeValue(forKey: videoId)
                setCurrentItem(url: cached.url, track: track, autoplay: autoplay, headers: cached.headers)
                scheduleStreamCache(track: track, url: cached.url,
                                    headers: cached.headers, quality: quality)
            } else {
                // PROXY-FIRST (1.17de): the server proxy URL is ready at
                // once (first byte ~2s even cold) while the on-device
                // resolve takes 30-90s on 3G (session 15s + player 30s,
                // x2 attempts). Waiting on the resolve first is what made
                // every cold track sit silent. Play the proxy NOW; the
                // resolve runs in the background and fills prefetchedURLs,
                // so a retry (or Previous) can start from the direct URL
                // at once. A late resolve never overrides a proxy that is
                // already playing (the guard below).
                if PlaybackRoute.phoneFirst {
                    startPhoneFirst(videoId: videoId, track: track, quality: quality,
                                    autoplay: autoplay, proxy: serverURL,
                                    generation: generation)
                } else {
                if let proxy = serverURL {
                    setCurrentItem(url: proxy, track: track, autoplay: autoplay)
                }
                coldResolveTask = Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let direct = await OnDeviceResolver.resolve(videoId: videoId, quality: quality, title: track.title, artist: track.artist, durationSec: (track.durationMs ?? 0) / 1000) {
                        guard generation == self.loadGeneration,
                              self.current?.id == trackId else { return }
                        self.prefetchedURLs[videoId] = (direct.url, direct.headers)
                        // The proxy item failed outright (or there is no
                        // item at all) and the direct URL is now in hand:
                        // swap it in instead of waiting for the failure
                        // path to re-resolve from scratch.
                        if (self.player.currentItem == nil || self.player.currentItem?.status == .failed
                            || self.installedTrackId != trackId),
                           !self.userStopped {
                            self.setCurrentItem(url: direct.url, track: track, autoplay: autoplay, headers: direct.headers)
                        }
                    }
                }
                }
            }
            // Build 172: no separate 25s watchdog task here. The
            // single cold-deadline owner (beginColdDeadline, 35s
            // total from load start) schedules the one recover
            // attempt inside the same budget and cancels losers at
            // expiry, instead of stacking 25s + recover + watch +
            // stall patience past 90s.
        }
        applyLoudness(for: track)
        installTimeObserver()
        // The lock screen is filled in before the first byte arrives, so it is
        // never holding the previous song's sleeve under the new title.
        // Do NOT clear the animated artwork here: the new animated artwork
        // replaces it when it is ready, and clearing it first leaves the
        // lock screen with no animation for this track.
        publishNowPlaying(reloadWidget: true)
        loadArtwork(for: track)
        // Build 200: still-first on EVERY load, paused included.
        // Local encode only (no animated download), so Low
        // Power/Low Data/Data-saver gates stay respected and a
        // paused cold-restore is fullscreen, not square card.
        if #available(iOS 26.0, *) {
            ensureCoverStillArtwork(for: track)
        }
        // Bundle 182 horizon: refill metadata as soon as a track
        // loads with <=3 upcoming, every queue kind. The PLAY
        // FIRST task below only refilled at index+1 == count and
        // only after confirmed playing, so a short queue reached
        // its tail before any fetch had even started.
        if upcomingCount <= 3 {
            ensureQueueHorizon(reason: "load-current")
        }
        // Day 1 motion speed: the animated-art fetch used to start
        // only after the song was playing (the PLAY FIRST task below),
        // so on an 11s resolve the video download began ~12s in and
        // the server convert + download often outran a 2-3 min track
        // ("the video doesn't get fetched before the track ends").
        // Start it the moment the track loads, in parallel with the
        // audio resolve: the /motion-art lookup also triggers the
        // server's mp4 pre-warm, so the convert is already running
        // while the audio loads. The fetch is token-guarded, so a
        // track change abandons it.
        // Bundle 182: a paused cold-restore preload must not
        // start animated-art downloads/exports, lyrics chains
        // and share prefetches before the user has pressed
        // anything -- that stack on cold open is memory + CPU
        // the background-kill report is about. resume() starts
        // them via refreshDeferredLoadExtras().
        if autoplay {
            deferredExtrasTrackId = track.id
            loadAnimatedArtwork(for: track)
        }
        // Lyrics speed: the lyrics fetch used to start only after the
        // song was playing (the PLAY FIRST task below), so the server's
        // cold provider chain (LRCLIB -> YTM -> lyrics.ovh -> Genius)
        // ran while the user was already staring at "Loading...".
        // Start it the moment the track loads, in parallel with the
        // audio resolve: the fetch warms the server's 24h lyrics cache
        // during the ~11s resolve, so opening the lyrics panel later
        // is a cache hit and instant. check() also records whether the
        // track has lyrics, so the three-dot menu knows without a
        // second fetch.
        if autoplay {
            loadTimedLyrics(for: track)
            // Bundle197: warm current + next lyrics in parallel
            // the moment the track loads (queue is already set),
            // not only in the delayed PLAY FIRST task below.
            preloadLyricsAroundCurrent()
            ShareCenter.shared.prefetchLyrics(track: track)
        }
        // PLAY FIRST. Everything below used to start in the same instant
        // as the song itself, on a one-core server that is also resolving
        // this track: three prepare() downloads, two warm-ups, a radio
        // top-up, lyrics and the animated-art download all competed with
        // the first byte. They now wait until this song is really playing
        // (or 45 s pass), then run -- and only ONE track ahead is
        // prepared, because a second cold download is a second yt-dlp.
        let startedId = track.id
        let startedIndex = index
        Task { @MainActor [weak self] in
            guard let self else { return }
            // Bundle 182: paused preload (cold restore) does no
            // prepare/warm/prewarm downloads at all. Horizon
            // metadata refill already ran in loadCurrent.
            if !autoplay { return }
            var waited = 0.0
            while waited < 45 {
                if self.current?.id != startedId { return }
                if self.player.timeControlStatus == .playing, self.position > 1.0 { break }
                try? await Task.sleep(nanoseconds: 500_000_000)
                waited += 0.5
            }
            guard self.current?.id == startedId else { return }
            if autoplay, self.player.timeControlStatus != .playing { return }
            // (Day 1) loadAnimatedArtwork now starts in loadCurrent, so
            // the motion fetch is already running by the time this task
            // fires. Calling it again here would bump motionToken and
            // restart the fetch from scratch.
            self.prepareNextTwo()
            self.warmNextTrack()
            self.warmPreviousTrack()
            // Day 1 motion speed: fetch the NEXT track's motion
            // payload now. The /motion-art call triggers the server's
            // mp4 pre-warm, so the next track's video is already
            // converting (or done) before it starts playing -- instead
            // of starting from zero when the song changes. This only
            // fetches the payload (a light call); the video itself is
            // downloaded by loadAnimatedArtwork when the track loads.
            if startedIndex + 1 < self.queue.count {
                self.prewarmMotion(for: self.queue[startedIndex + 1])
            }
            // Lyrics for the next track, warmed with the rest of
            // the PLAY FIRST work (never against the first byte):
            // by the track change its payload is already cached.
            self.preloadLyricsAroundCurrent()
            if self.upcomingCount <= 3 {
                self.ensureQueueHorizon(reason: "play-first")
            }
        }
        if !autoplay {
            // Load it paused: don't play, and don't buffer it --
            // loadNext() does the buffering when the track starts.
            // userStopped here is load-bearing: it stops the 350ms
            // re-arm below from resurrecting isLoading, and stops the
            // interruption handler from auto-playing a restored-but-
            // paused song. A paused load also cancels any owed
            // interruption resume and its timers.
            bumpAudioGeneration()
            resumeAfterInterruption = false
            resumeRetries = 0
            userStopped = true
            isPlaying = false
            isLoading = false
        }
        // A cold track is a server-side yt-dlp resolve, so surface the wait
        // instead of pretending playback started.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self else { return }
            if !self.userStopped, self.player.timeControlStatus != .playing { self.isLoading = true }
        }
        saveLastPlayed()
        // The Home Screen menu names the song that is playing now.
        Task { @MainActor in ShortcutCenter.update() }
        // Radio queue: each song starts its own algorithm. When the track
        // that just started is not the one the queue was seeded from,
        // replace what is coming next with fresh recommendations from
        // THIS song. Playlists, albums and artist radio are untouched.
        if isRadioQueue, let track = current, track.id != radioSeedId,
           !circleSuggestionIds.contains(track.id),
           let videoId = track.videoId {
            radioSeedId = track.id
            pruneStaleUpcoming(seed: track)
            reseedRadio(from: videoId)
        }
    }

    /// Build 172 single cold deadline owner: 35s TOTAL from load
    /// start for resolve + recover + watch. At 25s with nothing
    /// playing it spends the one recover attempt inside the same
    /// budget; at 35s it cancels every loser and skips once with
    /// the honest toast (failFastSkip). No stacked deadlines, no
    /// late loser installing paused/stale after the winner.
    private func beginColdDeadline(track: Track, videoId: String,
                                   quality: String, generation: Int) {
        coldOwnerTask?.cancel()
        let deadline = Date().addingTimeInterval(35)
        coldDeadlineAt = deadline
        coldTrackId = track.id
        coldOwnerTask = Task { @MainActor [weak self] in
            // Phase 1: the one in-budget recover (was the separate
            // 25s watchdog racing the first resolve).
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            guard let self, !Task.isCancelled,
                  generation == self.loadGeneration,
                  self.current?.id == track.id,
                  self.playbackIntent, !self.userStopped else { return }
            if self.player.timeControlStatus != .playing,
               self.position <= 0.5 {
                PlaybackDiag.bump("cold-watchdog")
                self.recoverColdStart(track: track, videoId: videoId,
                                      quality: quality, error: nil)
            }
            // Phase 2: hard expiry.
            let remaining = deadline.timeIntervalSinceNow
            if remaining > 0 {
                try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            }
            guard !Task.isCancelled,
                  generation == self.loadGeneration,
                  self.current?.id == track.id,
                  self.playbackIntent, !self.userStopped,
                  self.player.timeControlStatus != .playing,
                  self.position <= 0.5 else { return }
            PlaybackDiag.bump("cold-deadline")
            PlaybackDiag.note("cold deadline 35s: cancelling losers, skipping once")
            self.cancelColdLosers(exceptOwner: true)
            self.coldDeadlineAt = nil; self.coldTrackId = nil
            self.failFastSkip(failedId: track.id, error: nil)
        }
    }

    /// PHONE FIRST (1.17dr, SimpMusic's method). Resolve the stream URL on
    /// this phone and play it; the server proxy is only the fallback.
    /// - the proxy is NOT started alongside (that is what had the VPS
    ///   resolving every track from YouTube, which YouTube then blocks),
    ///   except as a safety net when the phone has produced nothing in 10 s;
    /// - a direct item that fails or never starts within 14 s drops to the
    ///   proxy, and the reason (HTTP status) is written to Settings >
    ///   Playback route, so the next phone report can be read exactly.
    private func startPhoneFirst(videoId: String, track: Track, quality: String,
                                 autoplay: Bool, proxy: URL?,
                                 generation: Int? = nil) {
        let generation = generation ?? loadGeneration
        PlaybackDiag.bump("phone-first-start")
        PlaybackDiag.maybeUpload()
        // Build 156: NO 10s safety-net proxy. Starting /audio while
        // the phone resolve was still running put the VPS back in
        // the resolve path on every slow track and fed the bot
        // wave. The proxy is installed exactly once, only after
        // the device resolve has actually failed; if that one
        // /audio attempt 502/503s, handleFailure device-resolves
        // again at once and otherwise skips with a toast.
        coldResolveInFlight = true
        coldResolveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.coldResolveInFlight = false }
            // Resolve budget shares the 35s cold deadline: leave
            // room for the item to start (or the owner to skip).
            let budget = max(5, min(20, (self.coldRemaining ?? 22) - 2))
            let direct = await OnDeviceResolver.resolve(videoId: videoId, quality: quality, budget: budget, title: track.title, artist: track.artist, durationSec: (track.durationMs ?? 0) / 1000)
            guard generation == self.loadGeneration,
                  self.current?.id == track.id else { return }
            // Bundle 184 (Excel Dec 26 cold start): the old
            // !userStopped guard killed this completion for the
            // paused cold-restore preload (restore sets
            // userStopped=true), so NO item ever installed on
            // phone-first and the first play tap paid a fresh
            // resolve from zero -- current song would not play,
            // Next (fresh load) would. Install always; decide
            // play/paused at landing time, so a play tap during
            // the preload resolve also takes effect on landing.
            let wantPlay = (autoplay || self.playbackIntent) && !self.userStopped
            if let direct {
                // Bundle 185: only skip install when THIS track's
                // item is already playing (proxy won). Bare
                // .playing discarded the tapped track when old
                // audio was sounding under its title.
                if self.installedTrackId == track.id,
                   self.player.timeControlStatus == .playing {
                    self.prefetchedURLs[videoId] = (direct.url, direct.headers)
                    return
                }
                self.setCurrentItem(url: direct.url, track: track, autoplay: wantPlay, headers: direct.headers)
                self.scheduleStreamCache(track: track, url: direct.url,
                                         headers: direct.headers, quality: quality)
                self.watchDirect(track: track, autoplay: wantPlay, proxy: proxy,
                                 generation: generation)
            } else if let proxy {
                PlaybackDiag.bump("resolve-failed-use-proxy")
                self.setCurrentItem(url: proxy, track: track, autoplay: wantPlay)
            } else if wantPlay {
                self.suggestYouTubeSignIn()
                self.failFastSkip(failedId: track.id, error: nil)
            }
            // Paused preload with no route: stay paused, no item;
            // the play tap reloads (resume nil-item branch).
        }
    }

    /// Watches a direct (phone-resolved) item. Playing within 14 s: counted
    /// as a success. Failed or silent: record why, then use the proxy.
    private func watchDirect(track: Track, autoplay: Bool, proxy: URL?,
                             generation: Int? = nil) {
        guard autoplay else { return }
        let generation = generation ?? loadGeneration
        coldWatchTask?.cancel()
        coldWatchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // The watch shares the cold deadline: it must resolve
            // to proxy/skip BEFORE the owner expires, never after.
            let watchUntil = Date().addingTimeInterval(14)
            let deadline = min(watchUntil, self.coldDeadlineAt ?? watchUntil)
            while Date() < deadline {
                if Task.isCancelled || generation != self.loadGeneration { return }
                if self.current?.id != track.id { return }
                if self.player.timeControlStatus == .playing, self.position > 0.5 {
                    PlaybackDiag.bump("direct-ok")
                    PlaybackDiag.note("direct URL is playing")
                    return
                }
                if let item = self.player.currentItem, item.status == .failed { break }
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
            guard generation == self.loadGeneration,
                  self.current?.id == track.id, !self.userStopped,
                  self.player.timeControlStatus != .playing else { return }
            // A track that really played (position > 5) and then
            // buffered past this 14s watch deadline is a mid-song
            // stall, not a dead cold start: hold and retry it in
            // place. Skipping here jumped Limerence -> IGWAGBD at
            // 0:16 with repeat-one ON (2026-12-21 video) -- the
            // listener asked for this song again, and a buffering
            // blip must never read as repeat not working.
            if self.position > 5 {
                self.retryMidSongStall()
                return
            }
            let item = self.player.currentItem
            let code = item?.errorLog()?.events.last?.errorStatusCode ?? 0
            PlaybackDiag.bump("direct-fail")
            PlaybackDiag.note("direct URL did not play: HTTP \(code) \(item?.error?.localizedDescription ?? "no player error")")
            if let proxy {
                self.setCurrentItem(url: proxy, track: track, autoplay: autoplay)
            } else {
                // Build 156: direct failed and no proxy fallback is
                // allowed on this path -- skip with a toast instead
                // of sitting silent at 0:00.
                self.failFastSkip(failedId: track.id, error: item?.error)
            }
        }
    }

    /// (FIX 8) A track could not play and the listener is signed out of
    /// YouTube: raise the sign-in prompt. One episode per failure --
    /// retrying the same dead track does not prompt again, and a track
    /// that plays clears the flag in setCurrentItem, so the next failure
    /// is a new episode.
    private func suggestYouTubeSignIn() {
        guard !YouTubeAuth.shared.isSignedIn, !youTubeSignInSuggested else { return }
        youTubeSignInSuggested = true
        youTubePromptEpisode += 1
    }

    /// Build 156: the ONLY queue prepares. Exactly the next 2
    /// tracks (next = download warm, next+1 = resolve warm),
    /// deduped per session in API.prepare. Preparing the whole
    /// queue / every visible row flooded /audio/prepare (81 in
    /// 10s, 2026-12-21 16:01), YouTube bot-checked the VPS IP,
    /// and the track actually playing 502'd in a loop.
    private func prepareNextTwo() {
        // Bundle 185 instant art: prefetch next covers (row +
        // hero sizes) so a skip/tap seeds from cache, no letter.
        ImageStore.shared.prefetch(
            (1...3).compactMap { off in
                index + off < queue.count ? queue[index + off] : nil
            }.flatMap { [$0.artURL(size: 240), $0.artURL(size: 768)] })
        for offset in 1...2 {
            let i = index + offset
            guard i < queue.count, let vid = queue[i].videoId,
                  !DownloadStore.shared.isDownloaded(vid) else { continue }
            API.shared.prepare(videoId: vid, download: offset == 1)
        }
    }

    /// Warm the next track on the idle player at track start
    /// (1.17de), so beginCrossfade finds a pre-buffered item.
    /// Extracted from loadCurrent so reseedRadio can re-warm after
    /// it replaces the tail: the warm-up runs before the reseed,
    /// so without this the warmed item was for a track that is no
    /// longer next (the user's "warm-up doesn't work").
    private func warmNextTrack() {
        // Build 156: device-resolve the NEXT track only, cache the
        // direct URL, and pre-buffer the idle player from that
        // direct URL. The old code seeded prefetchedURLs with the
        // server proxy URL and pre-buffered /audio on the idle
        // player: in a bot wave that was another 502, and at track
        // change loadCurrent played the seeded proxy first instead
        // of resolving on the phone (device-first rule inverted).
        guard index + 1 < queue.count,
              let nid = queue[index + 1].videoId,
              !DownloadStore.shared.isDownloaded(nid) else { return }
        if let cached = prefetchedURLs[nid], Self.urlHasFreshExpiry(cached.url) {
            prebufferIdle(videoId: nid, url: cached.url, headers: cached.headers)
            return
        }
        let nextTrack = queue[index + 1]
        Task { @MainActor [weak self] in
            guard let self,
                  let resolved = await OnDeviceResolver.resolve(
                      videoId: nid, quality: self.isDataSaver ? "low" : "high",
                      title: nextTrack.title, artist: nextTrack.artist, durationSec: (nextTrack.durationMs ?? 0) / 1000)
            else { return }
            self.prefetchedURLs[nid] = (resolved.url, resolved.headers)
            // Still the next track? Pre-buffer it on the idle
            // player so crossfade / skip starts with bytes ready.
            if self.index + 1 < self.queue.count,
               self.queue[self.index + 1].videoId == nid {
                self.prebufferIdle(videoId: nid, url: resolved.url,
                                   headers: resolved.headers)
            }
        }
    }

    private func prebufferIdle(videoId: String, url: URL, headers: [String: String]) {
        guard prebufferedVid != videoId, !isCrossfading else { return }
        let asset = AVURLAsset(url: url,
                               options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let warmItem = AVPlayerItem(asset: asset)
        idlePlayer.volume = 0
        idlePlayer.replaceCurrentItem(with: warmItem)
        AudioTap.attach(to: warmItem, on: idlePlayer)
        prebufferedVid = videoId
    }

    /// Top the upcoming queue back up from the track that just
    /// started. Build 89 (datfootdive "stay" -> Strei "Very Long"
    /// drift): this used to re-seed on EVERY track change, flow /
    /// generic radio first, plus unfiltered YouTube searches for
    /// similar artists -- each hop wandered further from the artist
    /// the user actually picked. Now:
    /// - only when fewer than 10 tracks are upcoming (a healthy
    ///   queue is left exactly as the user sees it; refill at the
    ///   tail is extendQueue/topUpRadio's job);
    /// - artistRadio for the ORIGINAL context artist (radioArtist,
    ///   else the current track's artist) is tried BEFORE generic
    ///   radio/flow for the seed;
    /// - server rows are coherent-only now (related / same artist /
    ///   same genre, possibly short or empty for an unknown seed),
    ///   so a short/empty answer falls through instead of padding
    ///   with unrelated songs;
    /// - phone-side YouTube rows only enter when their artist IS
    ///   the context artist -- similar-artist searches no longer
    ///   inject a new artist the server never vouched for.
    /// The track playing now, anything already played, user picks
    /// and the existing upcoming order are all kept untouched.
    private func reseedRadio(from videoId: String) {
        // Horizon 10, refill at 3: only fetch when 3 or fewer
        // upcoming remain; append to tail, never clear.
        guard upcomingCount <= 3 else { return }
        guard claimExtending() else { return }
        let seedTrackId = current?.id
        let contextArtist = (radioArtist ?? current?.artist)?.themisArtist
        Task { [weak self] in
            defer { self?.releaseExtending() }
            guard let self else { return }
            let played = Set(self.queue.prefix(self.index + 1).map { $0.id })
            var fresh: [Track] = []
            if let artist = contextArtist, !artist.isUnknownArtist,
               let radio = await self.retryOnce({
                   try await API.shared.artistRadio(
                       artist: artist, userId: Session.shared.userId,
                       exclude: self.queue.map { $0.id })
               }), !radio.isEmpty {
                fresh = radio
            } else if contextArtist == nil || contextArtist!.isUnknownArtist,
                      let radio = await self.retryOnce({
                try await API.shared.radio(seedVideoId: videoId,
                                           userId: Session.shared.userId,
                                           exclude: self.queue.map { $0.id })
            }), !radio.isEmpty {
                fresh = radio
            } else if (contextArtist == nil || contextArtist!.isUnknownArtist),
                      self.flowMixOn,
                      let flow = await self.retryOnce({
                          try await API.shared.flow(seedVideoId: videoId,
                                                    userId: Session.shared.userId)
                      }), !flow.isEmpty {
                self.isAutomixing = true
                fresh = flow
            }
            // YouTube (phone-side): fresh songs by the CONTEXT artist
            // that the catalogue does not have, interleaved with the
            // server rows so neither source crowds the other out.
            // A result whose channel artist is not the context artist
            // (covers, re-uploads, similar-artist drift) is dropped.
            if let artist = contextArtist, !artist.isUnknownArtist {
                let found = await OnDeviceResolver.search(query: artist, limit: 6)
                let yt = found.filter { track in
                    let a = track.artist.themisArtist.lowercased()
                    let want = artist.lowercased()
                    return !track.artist.isUnknownArtist
                        && (a == want || a.contains(want) || want.contains(a))
                }
                if !yt.isEmpty {
                    var mixed: [Track] = []
                    var fi = 0, yi = 0
                    while fi < fresh.count || yi < yt.count {
                        if yi < yt.count { mixed.append(yt[yi]); yi += 1 }
                        if fi < fresh.count { mixed.append(fresh[fi]); fi += 1 }
                    }
                    fresh = mixed
                }
            }
            // No artist identity, no entry (same guard as enqueueNext).
            fresh = fresh.filter { !$0.artist.isUnknownArtist }
            guard !fresh.isEmpty else { return }
            // The user moved on while this fetched: its context is
            // stale, and landing it now is exactly the drift bug.
            guard self.current?.id == seedTrackId else { return }
            let currentId = self.current?.id
            // (1.17dn) The existing upcoming queue is kept EXACTLY
            // as it is -- every track, in order, not just the user's
            // own picks. Adding a song must only insert that song; the
            // old reseed wiped every non-pick upcoming track and
            // replaced it with fresh radio, so the Up Next list the user
            // was looking at changed under them (and an in-flight reseed
            // landing right after an add read as the add changing the
            // queue). Fresh recommendations are appended only to fill
            // the upcoming list up to 30, deduped against what is
            // already there, so the queue stays endless and still
            // follows the current song as the old tail plays out.
            self.userQueuedIds.formIntersection(self.queue.map { $0.id })
            let kept = Array(self.queue.dropFirst(self.index + 1))
            let keptIds = Set(kept.map { $0.id })
            func key(_ track: Track) -> String {
                let raw = "\(track.title) \(track.artist)".lowercased()
                return raw.filter { $0.isLetter || $0.isNumber }
            }
            let keptKeys = Set(kept.map(key))
            let upcoming = fresh.filter { $0.id != currentId && !played.contains($0.id) && !keptIds.contains($0.id) && !keptKeys.contains(key($0)) }
            guard !upcoming.isEmpty || !kept.isEmpty else { return }
            // Keep everything up to and including the track playing now,
            // then the existing upcoming list untouched, then fresh
            // radio only to fill the horizon of 10 upcoming.
            // (du/151) ARTIST CAP: radio used to fill 27-30/30 with one
            // seed artist. Cap each artist to 3 in the upcoming list
            // (counting the kept upcoming too), so the queue actually
            // diversifies instead of repeating one artist.
            let want = max(0, 10 - kept.count)
            var artistCounts: [String: Int] = [:]
            for t in kept { artistCounts[t.artist.lowercased(), default: 0] += 1 }
            var picked: [Track] = []
            for t in upcoming {
                if picked.count >= want { break }
                let a = t.artist.lowercased()
                if artistCounts[a, default: 0] >= 3 { continue }
                artistCounts[a, default: 0] += 1
                picked.append(t)
            }
            // Through the gate: reseed used to assign the queue
            // directly, bypassing enqueueNext's BPM/genre/server-
            // gate check, dedupe, and tail-append. Kept upcoming
            // stays exactly as-is; picked rows must pass the same
            // gate as every other refill before they append.
            let added = self.enqueueNext(picked)
            print("[THEMIS-QUEUE] reseed gate kept=\(kept.count) picked=\(picked.count) added=\(added)")
            // The warm-up ran before this reseed, for a next track that
            // may no longer be next: re-warm for the actual next track.
            self.warmNextTrack()
        }
    }

    /// Bundle 185 (restored 191): cache the current track's file
    /// to disk after audio has first claim (15s in, still
    /// current), so the NEXT cold start plays from disk.
    /// Identity stamp = track title.
    private func scheduleStreamCache(track: Track, url: URL,
                                     headers: [String: String]?,
                                     quality: String) {
        streamCacheTask?.cancel()
        streamCacheTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard let self, !Task.isCancelled,
                  self.current?.id == track.id else { return }
            await StreamCache.shared.store(track: track, sourceURL: url,
                                           headers: headers,
                                           qualityOverride: quality)
        }
    }


    /// Bundle 185 (restored 191): phone-resolve behind a proxy
    /// preload item and swap to direct if it lands before
    /// playback starts.
    private func raceDirectBehindPreload(videoId: String, track: Track,
                                         quality: String, generation: Int) {
        coldResolveInFlight = true
        coldResolveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.coldResolveInFlight = false }
            guard let direct = await OnDeviceResolver.resolve(
                videoId: videoId, quality: quality, budget: 20,
                title: track.title, artist: track.artist,
                durationSec: (track.durationMs ?? 0) / 1000) else { return }
            guard generation == self.loadGeneration,
                  self.current?.id == track.id else { return }
            self.prefetchedURLs[videoId] = (direct.url, direct.headers)
            // Swap only if audio has not started; preserve position.
            guard self.player.timeControlStatus != .playing,
                  !self.isConfirmedPlaying else { return }
            let pos = self.position
            if pos > 1 {
                self.pendingRestorePosition = pos
                self.pendingRestoreTrackId = track.id
            }
            let wantPlay = self.playbackIntent && !self.userStopped
            PlaybackDiag.bump("cold-direct-swap")
            self.setCurrentItem(url: direct.url, track: track,
                                autoplay: wantPlay, headers: direct.headers)
            self.scheduleStreamCache(track: track, url: direct.url,
                                     headers: direct.headers, quality: quality)
        }
    }

    /// Sets the AVPlayerItem for the current track and starts it when asked.
    /// Called synchronously for a downloaded file, and from the resolve Task
    /// for a remote URL (on-device direct link, else the server proxy).
    private func setCurrentItem(url: URL, track: Track, autoplay: Bool, headers: [String: String]? = nil) {
        // A track is playing now: the sign-in suggestion is spent.
        youTubeSignInSuggested = false
        let item: AVPlayerItem
        if let headers {
            // The URL was resolved on the phone by the ANDROID_VR client.
            // googlevideo checks the User-Agent / Origin / Referer against
            // that client; a bare URL makes AVPlayer send Apple's default
            // UA and Google can 403 the stream. Inject them on the asset.
            let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
            item = AVPlayerItem(asset: asset)
        } else {
            item = AVPlayerItem(url: url)
        }
        // The web starts the next song as soon as it can play; waiting for
        // 10s of buffer first is the silence gap between tracks.
        // Bundle 185 (restored 191): paused cold-restore preload
        // buffers 30s so the play tap sounds at once; normal
        // loads keep 10s.
        item.preferredForwardBufferDuration =
            (pendingRestorePosition != nil && !autoplay) ? 30 : 10
        if let headers, url.host?.contains("googlevideo") == true {
            lastDirectURL = url
            lastDirectHeaders = headers
            lastDirectVideoId = track.videoId
            lastDirectTitle = track.title
        }
        // Pitch-preserving speed, and the visualizer tap on every item.
        item.audioTimePitchAlgorithm = .timeDomain
        // Audio effects (Sing / reverb / crossfeed) plus the visualizer
        // levels run through ONE combined MTAudioProcessingTap on the
        // item's audio mix (AudioTap). One tap only: an item has a single
        // audioMix, so the old two installers overwrote each other and
        // the effects tap never ran. Installed ALWAYS, even with no
        // effect on -- the visualizer needs it on every track.
        AudioTap.attach(to: item, on: player)
        player.defaultRate = Float(playbackRate)
        player.volume = 1
        player.replaceCurrentItem(with: item)
        installedTrackId = track.id
        // REPEAT-ONE FIX (1.17de): skippedTrackId is sticky -- next() /
        // previous() set it and only advanceAfterEnd's repeat-one branch
        // cleared it (while also returning without replaying), so once
        // the user skipped even once in a session, EVERY later track end
        // with repeat-one on hit that guard and the track sat stuck at
        // its end (Limerence 5:29/5:29, pause icon, no audio). Clear it
        // here, the moment the new item IS the player's currentItem: any
        // stale end notification from the old item is already filtered by
        // the end observer's identity check (item === player.currentItem),
        // so the flag is no longer needed -- and clearing it here keeps it
        // scoped to exactly the window it guards (between the skip and
        // the new item installing). Do NOT clear it in loadCurrent: the
        // old item is still current while the new one resolves, and a
        // stale end then would replay the old track.
        skippedTrackId = nil
        observe(item)
        // Local/cached items can already be ready before the status
        // observer fires; land a held hook seek now in that case.
        if item.status == .readyToPlay, let held = pendingSeek {
            pendingSeek = nil
            seek(held)
        }
        // Build 172 resume seek BEFORE play. The old code consumed
        // pendingRestorePosition here and sought only when
        // item.duration was already finite -- for a stream item
        // just installed it is NaN, so the seek was discarded,
        // play() started at 0:00, and the reopened track froze
        // buffering then restarted from the start with 0:48 still
        // showing (Excel Dec 24). Now the pending seek is held
        // until the item is ready, lands, and only then does
        // playback begin (yield/play decision made at that moment).
        // Bundle 182: seek lands for a PAUSED preload too, so
        // the first play tap sounds from the restored position
        // instead of 0:00 under a restored progress bar.
        if let pending = pendingRestorePosition, pending > 1,
           pendingRestoreTrackId == nil || pendingRestoreTrackId == track.id {
            isPlaying = false
            isLoading = playbackIntent && !userStopped
            position = pending
            publishNowPlaying(reloadWidget: true)
            scheduleRestoreSeek(item: item, track: track,
                                target: pending, autoplay: autoplay)
            return
        }
        beginPlaybackAfterInstall(autoplay: autoplay)
    }

    /// Build 172: wait for the item, seek to the restored
    /// position, then begin playback. Frozen deadline 10s: if the
    /// item/seek has not landed by then, begin anyway (the 35s
    /// cold owner still bounds the whole start) instead of
    /// sitting frozen -- and count it, so the failure class is
    /// visible in Settings diag.
    private func scheduleRestoreSeek(item: AVPlayerItem, track: Track,
                                     target: Double, autoplay: Bool) {
        restoreSeekTask?.cancel()
        restoreSeekTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline {
                guard self.player.currentItem === item,
                      self.current?.id == track.id else { return }
                if item.status == .failed { return }
                if item.status == .readyToPlay { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard self.player.currentItem === item,
                  self.current?.id == track.id else { return }
            // Near/at the end: nothing to resume into.
            let itemDur = item.duration.seconds
            let limit = itemDur.isFinite && itemDur > 5 ? itemDur
                : (self.catalogueDuration > 5 ? self.catalogueDuration : 0)
            if limit > 0, target >= limit - 2 {
                self.pendingRestorePosition = nil
                self.pendingRestoreTrackId = nil
                self.beginPlaybackAfterInstall(autoplay: autoplay || (self.playbackIntent && !self.userStopped))
                return
            }
            if item.status != .readyToPlay {
                PlaybackDiag.bump("resume-seek-timeout")
                PlaybackDiag.note("resume seek deadline: item not ready in 10s, playing anyway")
                self.pendingRestorePosition = nil
                self.pendingRestoreTrackId = nil
                self.beginPlaybackAfterInstall(autoplay: autoplay || (self.playbackIntent && !self.userStopped))
                return
            }
            let landed: Bool = await withCheckedContinuation { cont in
                self.player.seek(
                    to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: CMTime(seconds: 0.35, preferredTimescale: 600),
                    toleranceAfter: CMTime(seconds: 0.35, preferredTimescale: 600)
                ) { finished in cont.resume(returning: finished) }
            }
            guard self.player.currentItem === item,
                  self.current?.id == track.id else { return }
            self.pendingRestorePosition = nil
            self.pendingRestoreTrackId = nil
            self.position = target
            self.resetStallClock()
            self.lastAdvancePosition = target
            PlaybackDiag.bump(landed ? "resume-seek-landed" : "resume-seek-timeout")
            PlaybackDiag.set("resume-position-ms", Int(target * 1000))
            if let started = self.restoreStartedAt {
                PlaybackDiag.set("resume-ms",
                                 Int(Date().timeIntervalSince(started) * 1000))
            }
            self.beginPlaybackAfterInstall(autoplay: autoplay || (self.playbackIntent && !self.userStopped))
        }
    }

    /// The yield/play/paused decision for a freshly installed
    /// item, extracted so the restore seek can hold it until the
    /// seek lands (build 172).
    private func beginPlaybackAfterInstall(autoplay: Bool) {
        if autoplay && playbackIntent
            && (resumeAfterInterruption
                || ((primaryOtherAudioIsSounding || hasLiveCall)
                    && (otherAudioStartedAfterClaim || !explicitClaimIsFresh))) {
            // Build 172 diag: a yielded cold load is countable, with
            // the claim age that decided it.
            PlaybackDiag.bump("cold-yielded")
            if let claim = lastExplicitAudioClaimAt {
                PlaybackDiag.set("claim-age-ms",
                                 Int(Date().timeIntervalSince(claim) * 1000))
            }
            // Yielding load: a resume is owed from an interruption,
            // or this continuation (track advance / refill /
            // connectivity return) landed long after any explicit
            // tap while another app is sounding. Load paused and
            // let the bounded quiet watch bring it back once other
            // audio is truly quiet -- activating here stole audio
            // back mid-call / mid-voice-note / from another player.
            // A fresh explicit claim (play/DJ/skip tap, resolve
            // landing within 45s) still takes audio at once below.
            resumeAfterInterruption = true
            isPlaying = false
            isLoading = false
            scheduleQuietResume(generation: audioGeneration,
                                delays: [0.35, 1.5, 4.0, 10.0])
            publishNowPlaying(reloadWidget: true)
        } else if autoplay && playbackIntent {
            userStopped = false
            resumeAfterInterruption = false
            activateSession()
            player.play()
            // Do not claim playing until AVPlayer actually is -- but
            // do not clear the old state either: the instant the new
            // item is installed timeControlStatus is not .playing yet
            // (buffering), and forcing isPlaying=false here, together
            // with the .readyToPlay handler clearing isLoading, left
            // both flags false while the song was still loading, so
            // the play button fell back to the triangle. Keep
            // isLoading true until the player really is playing; the
            // time observer flips isPlaying on then.
            // Build 156 honest state: pause icon only when audio
            // is actually playing. Loading shows the wavy loader,
            // stopped/failed shows play -- never pause over silence.
            isPlaying = player.timeControlStatus == .playing
            isLoading = !isPlaying
            ensureAudibleAfterOpen()
        } else if autoplay {
            // Paused while this item was resolving: load it silent.
            isPlaying = false
            isLoading = false
        }
    }

    // MARK: - Last played (the mini player keeps the song that was there
    // before the app closed, like the web bar does on reload)
    private static let savedQueueKey = "themis.savedQueue"
    private static let savedUserQueuedKey = "themis.savedUserQueued"
    private static let savedIndexKey = "themis.savedIndex"
    private static let savedPositionKey = "themis.savedPosition"
    private static let savedPositionTrackIdKey = "themis.savedPositionTrackId"
    private static let savedPositionAtKey = "themis.savedPositionAt"
    /// Was the song actually playing when last saved? A force-close
    /// while playing resumes on reopen; a song the user paused
    /// stays paused (no autoplay for an intentional pause).
    private static let savedWasPlayingKey = "themis.savedWasPlaying"
    /// Bundle 182: queue context survives a kill. Without it a
    /// restored queue lost radioArtist/isRadioQueue, so refill
    /// had no artist to stay with and the tail dead-ended.
    private static let savedRadioArtistKey = "themis.savedRadioArtist"
    private static let savedIsRadioQueueKey = "themis.savedIsRadioQueue"
    private static let savedRadioSeedIdKey = "themis.savedRadioSeedId"
    private static let savedExplicitQueueKey = "themis.savedExplicitQueue"
    /// The playable proxy URL for the last track, saved with the queue:
    /// the in-memory prefetchedURLs is lost on a force-close, so without
    /// this the reopened app re-resolves the song (4-6s on 3G). The proxy
    /// URL carries the session token, so it plays at once with no resolve
    /// and no token lookup at launch.
    private static let savedPlayURLKey = "themis.savedPlayURL"
    private static let savedPlayVideoIdKey = "themis.savedPlayVideoId"
    // Bundle 185: direct (phone-resolved) URL + headers + resolved
    // title, so cold resume skips BOTH the phone resolve and the
    // server proxy first-byte. Identity re-checked on restore.
    private static let savedPlayHeadersKey = "themis.savedPlayHeaders"
    private static let savedPlayTitleKey = "themis.savedPlayTitle"
    /// Day 1: googlevideo URLs carry an `expire` unix timestamp and
    /// die hours after they are minted. A saved URL is only reusable
    /// when 60+ minutes remain; a proxy URL (no expire param) is
    /// always reusable. Returns false for a stale direct URL.
    nonisolated static func urlHasFreshExpiry(_ url: URL, minMinutes: Double = 60) -> Bool {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let raw = comps.queryItems?.first(where: { $0.name == "expire" })?.value,
              let exp = Double(raw) else { return true }
        return Date(timeIntervalSince1970: exp).timeIntervalSinceNow > minMinutes * 60
    }

    /// A cached playable URL waiting to be used by the next loadCurrent.
    /// Set only by restoreLastPlayed, consumed (cleared) by the first
    /// loadCurrent whose video id matches it.
    private var cachedPlayURL: URL?
    private var cachedPlayVideoId: String?
    private var cachedPlayHeaders: [String: String]?
    /// Last direct item installed (for saveLastPlayed persistence).
    private var lastDirectURL: URL?
    private var lastDirectHeaders: [String: String]?
    private var lastDirectVideoId: String?
    private var lastDirectTitle: String = ""
    private var streamCacheTask: Task<Void, Never>?
    /// A position saved from the last session, waiting for the item to
    /// load before it can be sought to. Applied in setCurrentItem.
    private var pendingRestorePosition: Double?
    /// Build 172: which track the pending restore seek belongs to,
    /// and when the restore began (resume-ms diag + frozen
    /// deadline). The seek is only consumed when it LANDS.
    private var pendingRestoreTrackId: String?
    private var restoreStartedAt: Date?
    private var restoreSeekTask: Task<Void, Never>?
    /// Day 1: a seek issued while the item is still loading is lost
    /// (AVPlayer drops it; the UI jumps but the playhead stays at
    /// 0:00). Hold it here and apply it when the item becomes
    /// readyToPlay (see observe's readyToPlay handler). Cleared on a
    /// track change, so a stale seek never lands in the wrong song.
    private var pendingSeek: Double?

    /// Build 172 lightweight position persist (1s tick): position +
    /// track identity + timestamp only, no whole-queue encode.
    /// Force-close loses at most ~1s, and the saved position can
    /// never be replayed onto a different track.
    private func savePositionOnly() {
        guard let track = current, playbackIntent || isPlaying,
              !userStopped else { return }
        let live = player.currentTime().seconds
        let savePosition = (live.isFinite && live > 0 && isConfirmedPlaying)
            ? (catalogueDuration > 2 ? min(live, catalogueDuration) : live)
            : position
        guard savePosition > 0 else { return }
        let d = UserDefaults.standard
        d.set(savePosition, forKey: Self.savedPositionKey)
        d.set(track.id, forKey: Self.savedPositionTrackIdKey)
        d.set(Date().timeIntervalSince1970, forKey: Self.savedPositionAtKey)
        d.set(true, forKey: Self.savedWasPlayingKey)
        PlaybackDiag.bump("resume-position-saved")
    }

    private func saveLastPlayed() {
        guard !queue.isEmpty else { return }
        // Bundle 182: save a bounded window (10 played + current
        // + all upcoming), not a queue that only ever grows.
        // The tick used to JSON-encode the whole thing every 2s
        // on the main actor; a long session made that a real
        // CPU/battery cost in the background.
        let windowStart = max(0, index - 10)
        let window = Array(queue[windowStart...])
        guard let data = try? JSONEncoder().encode(window) else { return }
        let d = UserDefaults.standard
        d.set(data, forKey: Self.savedQueueKey)
        d.set(Array(userQueuedIds), forKey: Self.savedUserQueuedKey)
        d.set(index - windowStart, forKey: Self.savedIndexKey)
        d.set(radioArtist, forKey: Self.savedRadioArtistKey)
        d.set(isRadioQueue, forKey: Self.savedIsRadioQueueKey)
        d.set(radioSeedId, forKey: Self.savedRadioSeedIdKey)
        d.set(explicitQueueIds, forKey: Self.savedExplicitQueueKey)
        // Build 172: persist the LIVE playhead (the position var
        // only moves on confirmed playing and can lag a seek/pause)
        // together with the track it belongs to, so a stale
        // position can never be applied to a different song.
        let live = player.currentTime().seconds
        let savePosition = (live.isFinite && live > 0 && isConfirmedPlaying)
            ? (catalogueDuration > 2 ? min(live, catalogueDuration) : live)
            : position
        d.set(savePosition, forKey: Self.savedPositionKey)
        d.set(current?.id ?? "", forKey: Self.savedPositionTrackIdKey)
        d.set(Date().timeIntervalSince1970, forKey: Self.savedPositionAtKey)
        d.set((isPlaying || playbackIntent) && !userStopped, forKey: Self.savedWasPlayingKey)
        // The playable URL for this track, so a reopened app resumes
        // from it instead of re-resolving. The tick calls this every
        // 2s and the track-change/background paths call it too, so the
        // URL is always the one for the song now playing. Only when the
        // session token exists: audioURL without a token builds a
        // token-less URL the server 401s, and that would be worse than
        // re-resolving.
        // Bundle 185 (restored 191): prefer the DIRECT
        // phone-resolved URL (fresh expiry >10min) over the
        // proxy URL for cold resume.
        if let vid = current?.videoId,
           let direct = lastDirectURL,
           lastDirectVideoId == vid,
           Self.urlHasFreshExpiry(direct, minMinutes: 10) {
            d.set(direct.absoluteString, forKey: Self.savedPlayURLKey)
            d.set(vid, forKey: Self.savedPlayVideoIdKey)
            d.set(lastDirectTitle, forKey: Self.savedPlayTitleKey)
            if let h = lastDirectHeaders,
               let hd = try? JSONEncoder().encode(h) {
                d.set(hd, forKey: Self.savedPlayHeadersKey)
            } else {
                d.removeObject(forKey: Self.savedPlayHeadersKey)
            }
        } else if let vid = current?.videoId, API.sessionToken() != nil,
           let url = API.audioURL(videoId: vid, quality: isDataSaver ? "low" : "high") {
            d.set(url.absoluteString, forKey: Self.savedPlayURLKey)
            d.set(vid, forKey: Self.savedPlayVideoIdKey)
            d.removeObject(forKey: Self.savedPlayHeadersKey)
            d.removeObject(forKey: Self.savedPlayTitleKey)
        }
    }

    /// Restore the last-played track on launch (1.17dc). The queue +
    /// position were saved on background/exit; loadCurrent's cached-URL
    /// path makes the track start instantly with no re-resolve.
    /// autoplay defaults to false: the app opening on its own must NOT
    /// start playing -- the song is loaded and paused, ready to play
    /// instantly when the user presses play. Only an explicit user
    /// action (the lockscreen resume widget) passes autoplay: true.
    private func restoreLastPlayed(autoplay: Bool = false) {
        // Bundle 182: explicit resume after a paused cold
        // restore plays the preloaded item in place instead of
        // re-decoding the saved queue and reloading the track.
        if autoplay, current != nil, player.currentItem != nil {
            resume()
            return
        }
        // Bundle198 cold cache: the last queue restores even
        // with no session token (expired login / offline cold
        // start) -- paused, downloads playable, never a blank
        // miniplayer. loadCurrent still gates streaming.
        guard let data = UserDefaults.standard.data(forKey: Self.savedQueueKey),
              let saved = try? JSONDecoder().decode([Track].self, from: data),
              !saved.isEmpty else { return }
        // Keep the saved catalogue durations (sanitised at decode:
        // <=2s rejected). Stripping them all forced the inflated
        // learned length in as the total (Cross 4:06 on relaunch);
        // the server refresh below still corrects the current row.
        queue = saved
        // Bundle 182: restore the refill context with the queue.
        // Legacy saves (pre-182) have none: infer same-artist
        // context from the restored current track so refill
        // still has an honest artist to stay with.
        radioArtist = UserDefaults.standard.string(forKey: Self.savedRadioArtistKey)
        isRadioQueue = UserDefaults.standard.bool(forKey: Self.savedIsRadioQueueKey)
        radioSeedId = UserDefaults.standard.string(forKey: Self.savedRadioSeedIdKey)
        explicitQueueIds = UserDefaults.standard.stringArray(
            forKey: Self.savedExplicitQueueKey) ?? []
        // Picks queued in the last session are picks still: restore
        // them (intersected with the restored queue) so the first
        // reseed after relaunch keeps them instead of wiping them.
        userQueuedIds = Set(UserDefaults.standard.stringArray(forKey: Self.savedUserQueuedKey) ?? []).intersection(saved.map { $0.id })
        index = min(UserDefaults.standard.integer(forKey: Self.savedIndexKey), saved.count - 1)
        let savedPosition = UserDefaults.standard.double(forKey: Self.savedPositionKey)
        // Show the song with its duration at once: the mini player and
        // the full player read these before any stream item exists, so
        // set them from the saved track now instead of waiting for
        // loadCurrent (which bails without a session token and would
        // leave 0:00 and an empty progress bar).
        if queue.indices.contains(index) {
            let track = queue[index]
            if let ms = track.durationMs, ms > 2000 {
                duration = Double(ms) / 1000
                catalogueDuration = duration
            }
            refreshDurationFromServer(for: track)
        }
        // Build 172: the saved position only applies to the track
        // it was saved for (legacy saves without an id are accepted
        // once, then rewritten with identity by the periodic save).
        let savedPositionTrackId = UserDefaults.standard.string(
            forKey: Self.savedPositionTrackIdKey)
        let positionMatches = savedPositionTrackId == nil
            || savedPositionTrackId!.isEmpty
            || savedPositionTrackId == queue[index].id
        let resumePosition = positionMatches ? savedPosition : 0
        position = resumePosition
        // Do not seek here: no item exists yet. Stash it with its
        // track identity; setCurrentItem holds playback until the
        // seek lands on the ready item (build 172 -- the old
        // consume-and-check-duration path discarded it on NaN
        // stream durations and restarted from 0:00).
        if resumePosition > 1 {
            pendingRestorePosition = resumePosition
            pendingRestoreTrackId = queue[index].id
            restoreStartedAt = Date()
            PlaybackDiag.bump("resume-restored")
            PlaybackDiag.set("resume-position-ms", Int(resumePosition * 1000))
        }
        // Resume from the cached playable URL: the proxy URL saved to
        // disk when this track started, so the reopened app plays it at
        // once with no re-resolve. Only when it belongs to this exact
        // track; anything else falls through to the proxy fast path.
        if let vid = queue[index].videoId,
           UserDefaults.standard.string(forKey: Self.savedPlayVideoIdKey) == vid,
           let urlString = UserDefaults.standard.string(forKey: Self.savedPlayURLKey),
           let url = URL(string: urlString),
           Self.urlHasFreshExpiry(url, minMinutes: 10),
           // Wrong-audio gate on the persisted direct URL too.
           OnDeviceResolver.identityAccept(
               resolvedTitle: UserDefaults.standard.string(
                   forKey: Self.savedPlayTitleKey) ?? "",
               title: queue[index].title) {
            cachedPlayURL = url
            cachedPlayVideoId = vid
            if let hd = UserDefaults.standard.data(
                   forKey: Self.savedPlayHeadersKey) {
                cachedPlayHeaders = try? JSONDecoder().decode(
                    [String: String].self, from: hd)
            }
        }
        // Build 156: no prepare for the restored current track --
        // prepare is next-2 only, and loadCurrent hits the route
        // it needs directly.
        // Bundle 182 (Excel Dec 26, supersedes wasPlaying
        // auto-resume): cold reopen is ALWAYS paused, whatever
        // was happening when iOS killed the app in the
        // background. The old wasPlaying branch auto-started a
        // cold load that showed a pause icon over silence, so
        // the first tap paused intent and the second tap paid
        // the resolve wait -- the pause-then-play dance.
        // wasPlaying stays saved for diagnostics only.
        _ = UserDefaults.standard.bool(forKey: Self.savedWasPlayingKey)
        // Bundle191: do NOT pin radioArtist to the restored track's
        // artist -- that made every relaunch an artist-radio context
        // and FlowMix (no-context only) could never drive refill.
        // Restored at/near the end: that song is finished.
        // Reopen replayable from 0, paused, with horizon refill
        // behind it -- never parked at 3:37/3:37, Up next empty.
        if catalogueDuration > 5, position >= catalogueDuration - 2 {
            position = 0
            pendingRestorePosition = nil
            pendingRestoreTrackId = nil
        }
        if autoplay {
            // Explicit widget/deep-link/resume tap only.
            claimAudioForExplicitPlay()
            consecutiveFailures = 0
            userPlayedThisLaunch = true
            userStopped = false
            isLoading = true
            loadCurrent(autoplay: true)
            ensureAudibleAfterOpen()
        } else {
            // Paused preload: install the item (cached URL /
            // local file / proxy) and land the restore seek
            // NOW, so one play tap sounds at once from the
            // restored position. No intent, no loading state,
            // play icon -- honest paused. Heavy extras
            // (animated art, lyrics, warms) stay deferred
            // until that tap (loadCurrent gates them).
            playbackIntent = false
            userStopped = true
            isPlaying = false
            isLoading = false
            resumeAfterInterruption = false
            loadCurrent(autoplay: false)
            // loadCurrent's paused branch re-asserts the above;
            // state it again so no async path can leave a
            // loading/pause icon on a cold open.
            playbackIntent = false
            userStopped = true
            isPlaying = false
            isLoading = false
        }
        // Queue must not reopen empty behind the current track.
        ensureQueueHorizon(reason: "restore")
        publishNowPlaying(reloadWidget: true)
    }

    func setVolume(_ value: Double) {
        manualVolume = Float(max(0, min(1, value)))
        loudnessFactor = manualVolume ?? 1
        // A manual volume change supersedes any DJ fade in flight
        // and lands at the ducked level while a DJ line talks;
        // unduck then fades to this exact new volume.
        djDuckFadeTask?.cancel()
        djDuckFadeTask = nil
        djDuckFadeGeneration += 1
        player.volume = targetVolume
    }

    var volume: Double { Double(player.volume) }

    func dontRecommend(_ track: Track) {
        var blocked = Set(UserDefaults.standard.stringArray(forKey: "dontRecommend") ?? [])
        if let vid = track.videoId { blocked.insert(vid) }
        blocked.insert(track.id)
        UserDefaults.standard.set(Array(blocked), forKey: "dontRecommend")
        let cur = current?.id
        queue.removeAll { $0.id == track.id && $0.id != cur }
        if let cur, let i = queue.firstIndex(where: { $0.id == cur }) { index = i }
        publishNowPlaying(reloadWidget: true)
    }
    /// Bundle198 hide song: local, reversible, filters queue +
    /// refill + explicit lists (HiddenSongs). Current song is
    /// never yanked mid-play; it just never comes back.
    func setHidden(_ track: Track, _ hidden: Bool) {
        HiddenSongs.setHidden(track, hidden)
        if hidden {
            let cur = current?.id
            queue.removeAll { $0.id == track.id && $0.id != cur }
            if let cur, let i = queue.firstIndex(where: { $0.id == cur }) { index = i }
            userQueuedIds.formIntersection(queue.map { $0.id })
            saveLastPlayed()
            publishNowPlaying(reloadWidget: true)
            ensureQueueHorizon(reason: "hide-song")
        }
    }

    /// Bundle198 queue reshuffle: re-roll Up Next only. Current
    /// song, played history and the listener's own queued picks
    /// (kept first, in order) never move.
    func reshuffleUpcoming() {
        guard index + 1 < queue.count else { return }
        let head = Array(queue[...index])
        let rest = Array(queue[(index + 1)...])
        let picks = rest.filter { userQueuedIds.contains($0.id) }
        var others = rest.filter { !userQueuedIds.contains($0.id) }
        guard others.count > 1 else { return }
        others.shuffle()
        others = Self.artistSpaced(others, after: head + picks)
        queue = head + picks + others
        if isShuffled { originalQueue = queue }
        saveLastPlayed()
        publishNowPlaying()
        preloadLyricsAroundCurrent()
    }

    func clearQueue() {
        guard index + 1 < queue.count else { return }
        queue.removeSubrange((index + 1)...)
        userQueuedIds = []
        publishNowPlaying(reloadWidget: true)
        preloadLyricsAroundCurrent()
        if let vid = current?.videoId { reseedRadio(from: vid) }
    }
    func moveQueue(from source: IndexSet, to destination: Int) {
        // List onMove destination is an index into the ORIGINAL
        // array (insert before that row). Removing first and
        // inserting at the raw destination landed every downward
        // move one row too far. Array.move(fromOffsets:toOffset:)
        // is the exact onMove semantics -- use it, don't re-derive.
        var items = queue
        items.move(fromOffsets: source, toOffset: destination)
        queue = items
        // An explicit reorder while shuffled is the listener's
        // chosen order: keep it as the order shuffle-off returns
        // to, instead of resurrecting the pre-shuffle queue and
        // silently undoing the reorder.
        if isShuffled { originalQueue = items }
        if let cur = current, let found = queue.firstIndex(where: { $0.id == cur.id }) { index = found }
        saveLastPlayed()
        publishNowPlaying()
        preloadLyricsAroundCurrent()
    }

    func removeFromQueue(at offsets: IndexSet) {
        let cur = current
        for i in offsets.sorted(by: >) where queue.indices.contains(i) { queue.remove(at: i) }
        userQueuedIds.formIntersection(queue.map { $0.id })
        if let cur, let found = queue.firstIndex(where: { $0.id == cur.id }) { index = found }
        else if !queue.isEmpty { index = min(index, queue.count - 1) }
        saveLastPlayed()
        publishNowPlaying()
        preloadLyricsAroundCurrent()
    }

    // MARK: - Sleep timer

    var sleepRemaining: TimeInterval? {
        guard let sleepUntil else { return nil }
        return max(0, sleepUntil.timeIntervalSinceNow)
    }

    func sleep(minutes: Int) {
        cancelSleep()
        sleepAtTrackEnd = false
        sleepUntil = Date().addingTimeInterval(TimeInterval(minutes * 60))
        startSleepCountdown()
    }

    func sleepAtEndOfTrack() {
        cancelSleep()
        sleepUntil = nil
        sleepAtTrackEnd = true
        publishNowPlaying()
    }

    func cancelSleep() {
        sleepTask?.cancel()
        sleepTask = nil
        sleepUntil = nil
        sleepAtTrackEnd = false
    }

    private func startSleepCountdown() {
        sleepTask?.cancel()
        sleepTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                if let until = self.sleepUntil, until.timeIntervalSinceNow <= 0 {
                    self.fadeOutAndPause()
                    return
                }
            }
        }
    }

    /// Bumped on every sleep-timer fade start, so a fading Task that
    /// finishes late can only clear fadeTask when it is still the
    /// current fade. Without this the tick's volume restore (which
    /// requires fadeTask == nil) stayed disabled forever after one
    /// sleep-timer fade, and a track left at volume 0 by an
    /// interrupted fade never came back -- "stays mute".
    private var fadeGeneration = 0

    private func fadeOutAndPause() {
        let startVolume = player.volume
        fadeTask?.cancel()
        fadeGeneration += 1
        let generation = fadeGeneration
        fadeTask = Task { [weak self] in
            defer {
                // The fade is over (finished, cancelled or stopped
                // early): clear the flag, but only when this Task is
                // still the current fade -- a newer fade must not be
                // wiped by an older Task finishing late.
                if self?.fadeGeneration == generation { self?.fadeTask = nil }
            }
            for step in 1...8 {
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard let self, !Task.isCancelled else { self?.player.volume = startVolume; return }
                guard !self.userStopped else { self.player.volume = startVolume; return }
                self.player.volume = startVolume * Float(1 - Double(step) / 8)
            }
            guard let self else { return }
            // Sleep-timer pause wins like a manual pause: no owed
            // resume or watchdog timer may restart playback after.
            self.bumpAudioGeneration()
            self.resumeAfterInterruption = false
            self.resumeRetries = 0
            self.playbackIntent = false
            self.userStopped = true
            self.player.pause()
            self.isPlaying = false
            self.player.volume = startVolume
            self.cancelSleep()
            self.publishNowPlaying(reloadWidget: true)
        }
    }

    /// Move past a track that can never play (no video id, no playable
    /// URL). Repeat-one is lifted just for this advance: replaying a
    /// track with no audio would seek + play on nothing and sit silent
    /// at 0:00 forever. The repeat branches in advanceAfterEnd are read
    /// synchronously, so restoring the mode right after the call is safe.
    private func advancePastUnplayable() {
        let savedRepeat = repeatMode
        if savedRepeat == .one { repeatMode = .off }
        advanceAfterEnd()
        repeatMode = savedRepeat
    }

    /// Build 172 end watchdog (Excel Dec 24: advance intermittent --
    /// manual next after 20-30s once, auto <10s the next). The
    /// catalogue-cap tick path needs itemDuration > catalogue+3 AND
    /// confirmed playing; DidPlayToEndTime never fires for a longer
    /// stream tail / waiting item; and the tick itself stops when
    /// the playhead freezes. This poll is position-based and
    /// independent: raw playhead within 1s of the effective end
    /// (catalogue cap when the item is known longer, else the
    /// item's own duration, else catalogue), frozen (or rate 0 /
    /// waiting) for 3s, intent on, not user-stopped -> advance
    /// ONCE. A stale advancingFor guard that already swallowed the
    /// end is cleared after 6s frozen so a refill/manual state can
    /// never wedge the queue at the end forever.
    private func checkEndWatchdog() {
        guard playbackIntent, !userStopped, let track = current,
              player.currentItem != nil else {
            endFrozenSince = nil; endFrozenTrackId = nil
            return
        }
        let raw = player.currentTime().seconds
        let itemDur = player.currentItem?.duration.seconds ?? 0
        let effectiveEnd: Double
        if catalogueDuration > 5, itemDur.isFinite, itemDur > catalogueDuration + 3 {
            effectiveEnd = catalogueDuration
        } else if itemDur.isFinite, itemDur > 5 {
            effectiveEnd = itemDur
        } else if catalogueDuration > 5 {
            effectiveEnd = catalogueDuration
        } else {
            endFrozenSince = nil; endFrozenTrackId = nil
            return
        }
        guard raw.isFinite, raw >= effectiveEnd - 1.0 else {
            endFrozenSince = nil; endFrozenTrackId = nil
            return
        }
        // A crossfade with a live incoming owns the advance; a
        // crossfade whose incoming never went live is cancelled by
        // advanceAfterEnd itself, so let it fall through.
        if isCrossfading,
           idlePlayer.rate > 0,
           idlePlayer.currentItem?.status == .readyToPlay {
            return
        }
        let stopped = player.rate == 0
            || player.timeControlStatus != .playing
        if endFrozenTrackId != track.id
            || abs(raw - endFrozenPosition) > 0.05 {
            // Still moving (a real tail playing out): re-arm.
            endFrozenTrackId = track.id
            endFrozenPosition = raw
            endFrozenSince = stopped ? Date() : nil
            return
        }
        if endFrozenSince == nil {
            if stopped { endFrozenSince = Date() }
            return
        }
        let frozenFor = Date().timeIntervalSince(endFrozenSince!)
        guard frozenFor >= 3 else { return }
        if advancingFor == track.id {
            // The end was already claimed but nothing moved: after
            // 6s frozen the guard is stale, clear and advance.
            guard frozenFor >= 6 else { return }
            advancingFor = nil
            PlaybackDiag.bump("end-guard-cleared")
        }
        // Bundle201: frozen at a truncated item's end while
        // the catalogue runs far longer is a cut-short song,
        // not a finished one -- retry the same track at the
        // position (cap 3) instead of advancing past it.
        if catalogueDuration > 60, raw > 30,
           itemDur.isFinite, itemDur > 5,
           itemDur < catalogueDuration - 30,
           raw < catalogueDuration - 30,
           midSongRetryCount < 3 {
            endFrozenSince = nil; endFrozenTrackId = nil
            PlaybackDiag.note("end watchdog cut-short itemDur=\(itemDur) catalogue=\(catalogueDuration): retry same track")
            retryMidSongStall()
            return
        }
        PlaybackDiag.bump("end-watchdog")
        PlaybackDiag.set("end-item-duration-ms",
                         itemDur.isFinite ? Int(itemDur * 1000) : 0)
        PlaybackDiag.set("end-queue-count", queue.count)
        PlaybackDiag.note("end watchdog advance repeat=\(repeatMode) queue=\(queue.count) itemDur=\(itemDur)")
        endFrozenSince = nil; endFrozenTrackId = nil
        advanceAfterEnd(endedTrackId: track.id)
    }

    /// - Parameter endedTrackId: the track that actually ended, captured
    ///   by the end observer before its Task hop. Nil when the caller does
    ///   not know (a track with no audio id in loadCurrent).
    private func advanceAfterEnd(endedTrackId: String? = nil) {
        // Repeat-tap guard (see toggleRepeat): an end-advance for
        // the tapped track landing within 2.5s of the tap is
        // deferred, then rechecked once. Repeat-one is exempt: its
        // branch replays the same track, which is what the tap
        // asked for. A genuinely ended track still advances, just
        // after the window, so the tap never reads as a skip.
        if repeatMode != .one,
           let tapId = lastRepeatTapTrackId, tapId == current?.id,
           endedTrackId == nil || endedTrackId == tapId {
            let sinceTap = Date().timeIntervalSince(lastRepeatTapAt)
            if sinceTap < 2.5 {
                if !repeatGuardRecheckPending {
                    repeatGuardRecheckPending = true
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: UInt64((2.6 - sinceTap) * 1_000_000_000))
                        guard let self else { return }
                        self.repeatGuardRecheckPending = false
                        // Only advance if the track really is at its
                        // end now; otherwise the deferred event was
                        // a coinciding cap/net trigger and the song
                        // simply keeps playing.
                        let raw = self.player.currentTime().seconds
                        let itemDur = self.player.currentItem?.duration.seconds ?? 0
                        let atEnd = (self.duration > 5 && raw.isFinite && raw >= self.duration - 2)
                            || (itemDur.isFinite && itemDur > 5 && raw.isFinite && raw >= itemDur - 2)
                            || self.player.rate == 0
                        if self.current?.id == tapId, atEnd, !self.userStopped {
                            self.advanceAfterEnd(endedTrackId: tapId)
                        }
                    }
                }
                return
            }
        }
        // (du/151) SINGLE-OWNER ADVANCE. The end observer and
        // finishCrossfade both advance the index; both firing for one
        // track end skipped a song. Two guards, in order:
        // (a) The track that ended is no longer current — a crossfade
        //     or a manual skip already moved on — so this end event is
        //     stale. Applies to every path, not just repeat-one.
        if let ended = endedTrackId, ended != current?.id { return }
        // (b) A crossfade is in progress: it owns this advance.
        //     finishCrossfade commits it when the fade completes.
        //     (du/152, Claude) But the guard used to SWALLOW a real end:
        //     if the outgoing hits its end while beginCrossfade is still
        //     waiting up to 4s for the incoming item, DidPlayToEndTime
        //     fires, returns here, then the fade aborts (incoming never
        //     ready) and nothing re-fires advanceAfterEnd — the track
        //     sits at 2:13/2:13 forever. Only ignore the end if the
        //     incoming track is genuinely playing (the fade is
        //     succeeding). Otherwise cancel the fade, clear the flag,
        //     restore the volume, and fall through to the normal advance.
        if isCrossfading {
            let incomingLive = idlePlayer.rate > 0 && idlePlayer.currentItem?.status == .readyToPlay
            if incomingLive { return }
            crossfadeTask?.cancel()
            isCrossfading = false
            idlePlayer.pause()
            player.volume = targetVolume
        }
        // The recommender only learns from events: a finished play is a
        // complete (+1), sent the moment the track ends.
        if let t = current {
            API.shared.markPlayed(t, msPlayed: Int(displayDuration * 1000), learnedDurationMs: currentLearnedDurationMs)
            reportCompletion(source: "natural_end")
        }
        // One advance per track end (web: _advancedFor). The clock and the
        // end notification both call this; without the guard the queue can
        // skip two tracks at once and land on a cold resolve.
        if let id = current?.id, advancingFor == id { return }
        advancingFor = current?.id
        PlaybackDiag.bump("end-advance")
        PlaybackDiag.set("end-queue-count", queue.count)
        endFrozenSince = nil; endFrozenTrackId = nil
        if sleepAtTrackEnd {
            pause()
            cancelSleep()
            return
        }
        if repeatMode == .one {
            // An explicit Next/Previous away from the track that just
            // ended beats repeat-one. The end notification can fire
            // after the user already moved on -- the old item is still
            // the player's current item while the next one resolves on
            // slow 3G, so the identity checks pass and the old song
            // replays. `skippedTrackId` is set synchronously by
            // next()/previous(), so no async race can beat it.
            // A manual Next/Previous beats repeat-one. The end
            // notification can fire after the user already moved on, and
            // the observer captures current?.id AFTER next() changed the
            // index, so the ended id is the NEW track's, not the one that
            // ended -- comparing ids missed and the old song replayed,
            // fighting loadCurrent until the player stuck. Any pending
            // manual skip means "do not replay", whatever id arrived.
            if skippedTrackId != nil {
                skippedTrackId = nil
                return
            }
            // Only replay when the track that ended is still the one
            // playing. If the user tapped Next after the end fired, the
            // queue has already moved on: replaying here would restart
            // the new song (or the old one) and Next would look broken
            // until repeat was turned off. Returning is correct — the
            // manual Next already loaded the next track.
            guard endedTrackId == nil || endedTrackId == current?.id else { return }
            // Keep repeating: the one-advance guard above (advancingFor) is
            // only cleared by loadCurrent, and repeat-one never loads a new
            // track, so without this the second end of the same song was
            // swallowed and the song stopped after a single repeat.
            // Seek is async: play() called right after seek() can be
            // absorbed, leaving the player paused at 0 so the repeat dies
            // after a play or two. Play only once the seek has landed.
            advancingFor = nil
            position = 0
            resetStallClock()
            lastAdvancePosition = 0
            let generation = audioGeneration
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor in
                    // A manual pause or a new interruption during
                    // the seek bumps the generation: the repeat
                    // must not play over either.
                    guard let self, generation == self.audioGeneration,
                          !self.userStopped, self.playbackIntent,
                          !self.resumeAfterInterruption else { return }
                    self.player.play()
                    self.isPlaying = self.player.timeControlStatus == .playing
                    self.publishNowPlaying(reloadWidget: true)
                }
            }
            publishNowPlaying(reloadWidget: true); return
        }
        if repeatMode == .all, index + 1 >= queue.count, !queue.isEmpty {
            index = 0; loadCurrent(autoplay: true); return
        }
        if index + 1 < queue.count {
            index += 1
            loadCurrent(autoplay: true)
            return
        }
        guard let seed = current?.videoId else {
            // Clear the one-advance guard: leaving it set blocked
            // the tick safety net and any late refill from ever
            // advancing past this track.
            advancingFor = nil
            isPlaying = false
            playbackIntent = false
            position = duration
            // Lane D: playback stopped for good -- clear the
            // animated wallpaper instead of publishing the
            // ended song as a paused session forever.
            clearNowPlayingSession()
            return
        }
        // Bundle 182: one extendQueue shot used to be the whole
        // plan; its failure left intent on, isPlaying off, pause
        // icon showing, Up next empty, and NO timer that could
        // ever retry (the tick stops when the player pauses).
        // Now: honest loading state + bounded backoff retries
        // (5s/15s/45s, independent of the tick), then an honest
        // stopped state with a play icon. advancingFor stays set
        // through the chain so completion is reported once and
        // the safety net cannot double-advance; a user pause
        // cancels the chain (pause()).
        isPlaying = false
        isLoading = true
        position = duration
        publishNowPlaying(reloadWidget: true)
        tailRetryTask?.cancel()
        tailRetryTask = Task { [weak self] in
            let delays: [Double] = [0, 5, 15, 45]
            for (attempt, delay) in delays.enumerated() {
                if delay > 0 {
                    try? await Task.sleep(for: .seconds(delay))
                }
                guard let self, !Task.isCancelled,
                      self.playbackIntent, !self.userStopped,
                      self.current?.videoId == seed else { return }
                self.tailRetryCount = attempt
                let added = await self.extendQueue(from: seed)
                guard !Task.isCancelled, self.playbackIntent,
                      !self.userStopped,
                      self.current?.videoId == seed else { return }
                if added, self.index + 1 < self.queue.count {
                    self.tailRetryCount = 0
                    self.advancingFor = nil
                    self.index += 1
                    self.loadCurrent(autoplay: true)
                    return
                }
                PlaybackDiag.bump("tail-refill-starved")
                print("[THEMIS-QUEUE] tail refill starved attempt=\(attempt) seed=\(seed)")
            }
            guard let self, !Task.isCancelled else { return }
            // Every honest source came back empty. Stop claiming
            // playback: play icon, tap play retries refill then
            // replays (resume()'s ended branch). Never pause
            // icon over silence again.
            self.advancingFor = nil
            self.playbackIntent = false
            self.isPlaying = false
            self.isLoading = false
            self.position = self.duration
            self.lastError = "Couldn't load more songs — tap play to try again"
            // Lane D: queue ended, nothing playing -- the
            // animated art must not stay as lockscreen
            // wallpaper. Clear the session; tap play restores
            // it (resume replay publishes again).
            self.clearNowPlayingSession()
        }
    }

    // MARK: - Loudness

    /// The server measures each track's integrated loudness and returns the
    /// gain that brings it to the same level as everything else. It attenuates
    /// only (never above unity), so nothing clips; a track that has not been
    /// measured yet simply plays at its own level.
    private func applyLoudness(for track: Track) {
        guard normaliseOn else { return }
        loudnessToken += 1
        let token = loudnessToken
        guard let videoId = track.videoId else { return }
        Task { [weak self] in
            var factor: Double?
            for _ in 0..<3 {
                factor = await API.shared.loudness(videoId: videoId)
                if factor != nil { break }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            guard let self, token == self.loudnessToken, let factor else { return }
            // (dt/150) The old cap [0.25, 1.0] could only turn tracks
            // DOWN, never UP — so the server's +9 dB boost for quiet
            // tracks never reached the speaker and THEMIS stayed
            // quieter than Spotify. Allow the boost: the server already
            // caps the gain at +9 dB (factor ~2.82), so 3.0 covers its
            // full range without adding clipping risk.
            self.loudnessFactor = Float(max(0.25, min(3.0, factor)))
            self.loudnessCache[videoId] = self.loudnessFactor
            if self.manualVolume == nil {
                // Duck-aware: a loudness landing under a DJ line
                // must not slam music back to full volume. Retarget
                // a fade in flight so unduck lands on the new exact
                // volume; otherwise set the current target level.
                if self.djDuckFadeTask != nil {
                    self.fadeVolumeForDJ(to: self.targetVolume,
                                         duration: self.djDucked ? 0.30 : 0.70)
                } else {
                    self.player.volume = self.targetVolume
                }
            }
        }
    }

    // MARK: - Item health

    private func observe(_ item: AVPlayerItem) {
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, item === self.player.currentItem else { return }
                switch item.status {
                case .readyToPlay:
                    // Ready is not playing: on 3G the item is ready
                    // while AVPlayer is still waitingToPlayAtSpecifiedRate
                    // (buffering). Clearing isLoading here opened the
                    // triangle gap -- keep it until timeControlStatus is
                    // actually .playing. A user pause mid-load must not
                    // be undone by this handler.
                    if !self.userStopped {
                        self.isLoading = self.player.timeControlStatus != .playing
                    }
                    // A track whose catalogue/learned duration is missing
                    // (a download built from the index, or a track the
                    // server never tagged) shows 0:00 until the item
                    // itself reports its length. Fill it in from the
                    // loaded item, once, so the progress bar and the mini
                    // player are right even offline. But the catalogue
                    // can ALSO be longer than the song: trusting it then
                    // gives the track extra duration just to meet the
                    // catalogue timing. The track ends at whichever is
                    // shorter -- the audio's real end, or the catalogue
                    // length for a stream that runs long (Blem). So clamp
                    // DOWN to the item when it is shorter, and keep the
                    // catalogue cap when the item is longer.
                    if self.catalogueDuration <= 2, let cur = self.current {
                        // No catalogue duration: total stays 0:00
                        // until the server refresh lands. The stream
                        // length is never shown (extra duration).
                        self.duration = 0
                        self.refreshDurationFromServer(for: cur)
                    }
                    if let resumeAt = self.pendingResumeAt {
                        self.pendingResumeAt = nil
                        if resumeAt > 1 {
                            self.seek(resumeAt)
                        }
                    }
                    // Day 1: a seek held while the item was loading
                    // lands now that it is ready. The item is
                    // readyToPlay here, so seek() applies it at once
                    // instead of re-holding it.
                    if let held = self.pendingSeek {
                        self.pendingSeek = nil
                        self.seek(held)
                    }
                case .failed:
                    self.handleFailure(item.error)
                default:
                    break
                }
            }
        }
    }

    /// True when the installed item is the server /audio proxy.
    private var currentItemIsProxy: Bool {
        guard let url = (player.currentItem?.asset as? AVURLAsset)?.url
        else { return false }
        return url.host == API.base.host && url.path == "/audio"
    }

    /// Build 156: a cold start died (proxy 502/503, wedged item,
    /// 25s watchdog). Device-resolve the direct upload IMMEDIATELY
    /// -- once, no sleep, no proxy retry -- and play it; if the
    /// phone cannot resolve either, skip to the next track with a
    /// toast. Never the old loop: proxy -> retry -> proxy -> ...
    /// (7x 502, stuck 0:00, pause icon, 2026-12-21 16:01).
    private func recoverColdStart(track: Track, videoId: String,
                                  quality: String, error: Error?) {
        guard current?.id == track.id, playbackIntent, !userStopped else { return }
        // One recover per load, inside the cold deadline. A second
        // caller (watchdog vs failure vs toggle) is a loser: the
        // owner expiry is the honest end, not another resolve.
        guard coldRecoveredGeneration != loadGeneration else { return }
        coldRecoveredGeneration = loadGeneration
        let generation = loadGeneration
        PlaybackDiag.bump("cold-recover")
        isPlaying = false
        isLoading = true
        PlaybackDiag.note("cold start failed: device-resolving direct")
        OnDeviceResolver.evict(videoId: videoId, quality: quality)
        coldRecoverTask?.cancel()
        coldRecoverTask = Task { @MainActor [weak self] in
            guard let self, generation == self.loadGeneration,
                  self.current?.id == track.id,
                  !self.userStopped, self.playbackIntent else { return }
            let budget = max(3, min(12, (self.coldRemaining ?? 14) - 2))
            if let direct = await OnDeviceResolver.resolve(videoId: videoId, quality: quality, budget: budget, title: track.title, artist: track.artist, durationSec: (track.durationMs ?? 0) / 1000) {
                guard generation == self.loadGeneration,
                      self.current?.id == track.id, !self.userStopped else { return }
                self.resetStallClock()
                self.setCurrentItem(url: direct.url, track: track,
                                    autoplay: true, headers: direct.headers)
                // Direct item also dead/silent: watchDirect's one
                // proxy fallback would re-enter /audio in the wave,
                // so pass no proxy -- it suggests sign-in and the
                // watchdog/failure path skips with a toast.
                self.watchDirect(track: track, autoplay: true, proxy: nil,
                                 generation: generation)
            } else {
                guard generation == self.loadGeneration,
                      self.current?.id == track.id else { return }
                self.failFastSkip(failedId: track.id, error: error)
            }
        }
    }

    /// One retry in place, then stop — for a track that never really
    /// started. A stale session token in a queue that was built hours
    /// ago fails exactly once, and rebuilding the URL picks up the
    /// fresh token. After that the player stops with a message — it
    /// never advances to the next track on its own. Advancing on a
    /// failure is what made a stalled song jump away while the user
    /// was listening; a stall is the network, not the song, so the
    /// user taps play (same song, re-resolves) or next.
    ///
    /// A track that was REALLY PLAYING and died mid-song never
    /// reaches this logic: it routes to retryMidSongStall (below),
    /// which holds the position and retries in place until the
    /// audio is back.
    private func handleFailure(_ error: Error?) {
        // (du/152, Claude) Stop sending track-end failures to the
        // mid-song path. A failure within 1.5s of the item's OWN
        // duration is a finished track, not a stall: advance instead
        // of retryMidSongStall (which would hold the position and
        // retry a track that already ended). Uses the item's duration,
        // not the catalogue's, so it can't cut a song short.
        let _dur = player.currentItem?.duration.seconds ?? 0
        // Bundle201: not a finished track when the catalogue
        // runs far past this short item (cut past 1min) --
        // fall through to the mid-song retry below instead
        // of advancing. Bounded there (6 attempts, then stop
        // on the song); the end observer caps its own at 3.
        let _cutShort = catalogueDuration > 60 && position > 30
            && _dur.isFinite && _dur > 5
            && _dur < catalogueDuration - 30
            && position < catalogueDuration - 30
        if _dur.isFinite, _dur > 5, position >= _dur - 1.5, !_cutShort {
            advanceAfterEnd(endedTrackId: current?.id)
            return
        }
        // MID-SONG STALL (1.17dh): the track was playing and died
        // partway through. Hold the position and retry it — do not
        // spend the single in-place retry and fail fast to next(),
        // which at the end of a queue ends in pause() on the dead
        // track (the silent 1:11 the user reported). This runs
        // before the offline check on purpose: a flapping
        // reachability reading must not kill a song that was
        // playing, and the retry loop is bounded (6 attempts), so
        // a truly dead connection costs little.
        if position > 5, !userStopped {
            retryMidSongStall()
            return
        }
        // Offline: retrying a dead connection only burns battery and
        // spins the queue through tracks that will all fail the same
        // way. Stop here; the Downloads playlist is the offline answer.
        if Connectivity.shared.isOffline {
            awaitingConnectivity = true
            isPlaying = false
            isLoading = false
            lastError = "You're offline — play your downloads"
            return
        }
        isLoading = false
        isPlaying = false
        let failedId = current?.id
        guard let failedId else { return }
        // Build 156: /audio 502/503 (or any cold proxy failure at
        // 0:00) never retries the proxy and never hunts alternate
        // uploads while the user stares at 0:00. Device-resolve
        // direct immediately; else skip + toast (recoverColdStart).
        if currentItemIsProxy, position <= 5,
           let track = current, let vid = track.videoId {
            let code = player.currentItem?.errorLog()?.events.last?.errorStatusCode ?? 0
            PlaybackDiag.note("proxy failed HTTP \(code): direct resolve or skip")
            logResolveFailure(videoId: vid, stage: "proxy-\(code)",
                              error: error?.localizedDescription ?? "proxy failed")
            recoverColdStart(track: track, videoId: vid,
                             quality: isDataSaver ? "low" : "high",
                             error: error)
            return
        }
        // (du/152, Claude) Don't retry deterministic failures. A
        // bot-check / 403 / 429 resolve failure will fail the same way
        // for the whole wave — retrying it 3x (0.5/1.0/1.5s sleeps +
        // unbounded resolves) is seconds of dead air on a finished
        // track. Force the retry count past the cap so it falls straight
        // through to the fail-fast skip below (next track). The
        // on-device resolver was already tried during loadCurrent
        // (startPhoneFirst / background resolve); retrying it here
        // would not change the outcome for a deterministic block.
        let _msg = (error?.localizedDescription ?? "").lowercased()
        let _isBlock = _msg.contains("sign in") || _msg.contains("bot") || _msg.contains("confirm you're not") || _msg.contains("403") || _msg.contains("429")
        if _isBlock {
            retryCount = 99
        }
        // Day 0: a deterministic resolve failure is a failure, not a
        // taste signal. Log the stage + error for diagnosis.
        if let vid = current?.videoId {
            logResolveFailure(videoId: vid, stage: _isBlock ? "resolve-blocked" : "resolve-failed",
                              error: error?.localizedDescription ?? "unknown")
        }
        // (1.17dj) A track that starts then dies a few seconds in is
        // NOT unplayable -- it is a stream that broke. The old code
        // retried once, then advanced (next()), so two tracks that
        // both die early bounced back and forth forever (the flip
        // the user recorded: Do Sum <-> Heaven, each restarting at
        // 0:00). Retry the SAME track up to 3 times, alternating the
        // proxy and the direct URL like retryMidSongStall does, and
        // only advance once both paths have failed. A genuinely dead
        // track still advances (bounded), and the consecutiveFailures
        // circuit breaker still stops the queue after ~4 dead tracks.
        if retryCount < 1 {
            retryCount += 1
            lastError = nil
            // Resume where it stopped, not from the start.
            pendingResumeAt = max(0, position - 1)
            isLoading = true
            let attempt = retryCount
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(500 * attempt) * 1_000_000)
                guard let self, self.current?.id == failedId,
                      self.playbackIntent, !self.userStopped else { return }
                // Day 1: a 403 means the URL itself is dead (expired
                // googlevideo link). Drop any prefetched URL for this
                // video so the retry resolves fresh instead of
                // replaying the same dead link.
                if let videoId = self.current?.videoId,
                   (self.player.currentItem?.error as? NSError)?.code == 403
                    || (error as? NSError)?.code == 403 {
                    self.prefetchedURLs.removeValue(forKey: videoId)
                }
                // (du/152, Claude) Try the on-device resolver FIRST:
                // it is the only working path in a bot wave. The old
                // code tried it only on even attempts, so the first
                // retry hit the dead server proxy.
                if let videoId = self.current?.videoId, let currentTrack = self.current,
                   let direct = await OnDeviceResolver.resolve(videoId: videoId, quality: self.isDataSaver ? "low" : "high", title: currentTrack.title, artist: currentTrack.artist, durationSec: (currentTrack.durationMs ?? 0) / 1000) {
                    guard self.current?.id == failedId else { return }
                    self.resetStallClock()
                    if let track = self.current {
                        self.setCurrentItem(url: direct.url, track: track, autoplay: true, headers: direct.headers)
                    }
                } else {
                    self.loadCurrent(autoplay: true)
                }
            }
            return
        }
        // Day 1 build 2: before skipping, try the track's alternate
        // uploads (same song, different video). The server's alternate
        // fallback is wave-gated, so the phone tries them here. Async,
        // so the skip below is deferred into the same task: if an
        // alternate plays, there is no skip at all.
        let failedTrack = current
        let failedError = error
        Task { [weak self] in
            guard let self, self.playbackIntent, !self.userStopped else { return }
            if let track = failedTrack, await self.tryAlternateUploads(for: track) {
                return
            }
            await MainActor.run {
                guard self.current?.id == failedId else { return }
                self.failFastSkip(failedId: failedId, error: failedError)
            }
        }
        return
    }

    /// The old fail-fast skip, extracted from handleFailure so the
    /// alternate-upload attempt can run first (Day 1 build 2).
    private func failFastSkip(failedId: String, error: Error?) {
        // Repeat-one + a track that really played: never skip it.
        // Every failure path (watchDirect deadline, cold-start
        // recovery, alternate uploads) funnels here, and this
        // function lifts repeat-one to call next() -- so one
        // buffering failure at 0:16 advanced past a repeat-one
        // song (Limerence -> IGWAGBD, 2026-12-21). Hold the
        // position and retry the same track instead; the bounded
        // mid-song retry stops ON the song if it stays dead.
        // A repeat-one track that never started (position <= 5)
        // still skips below, so a dead song cannot loop forever.
        if repeatMode == .one, position > 5, current?.id == failedId, !userStopped {
            retryMidSongStall()
            return
        }
        // (FIX 8) A skip past a track that could not play is a failure
        // the listener can act on: offer the YouTube sign-in.
        suggestYouTubeSignIn()
        // (1.17de) Move on to the next track instead of sitting silent
        // on this one -- a dead track never starts on its own, and the
        // old "stop on the same song" left the user staring at a silent
        // player. The consecutive-failures guard stops the queue after
        // ~4 dead tracks in a row (a dead network fails every track the
        // same way; spinning through the whole queue would burn it). A
        // repeat-one queue must not replay the dead track, so it is
        // lifted just for this advance and restored after. The tick
        // resets consecutiveFailures the moment a track really plays
        // (position > 5), so one genuinely broken song can still be
        // skipped past later.
        isPlaying = false
        isLoading = false
        consecutiveFailures += 1
        // (du/152, Claude) Don't halt the queue at 4 consecutive skips
        // unless offline. In a bot wave, four skips in a row is normal
        // (every track fails the same way) and halting is just another
        // stall with a message. Keep skipping to find a playable track;
        // the queue is finite and extendQueue stops it. (The tick
        // already resets consecutiveFailures the moment a track really
        // plays, position > 5.)
        if consecutiveFailures >= 3 {
            if Connectivity.shared.isOffline { awaitingConnectivity = true }
            lastError = "Songs aren't available right now — tap play to try again"
            ToastCenter.shared.show(lastError ?? "")
            publishNowPlaying(reloadWidget: true)
            return
        }
        // (du/151) SHOW WHY: the old code cleared lastError here, so a
        // skipped track vanished silently. Name the reason instead — the
        // Now Playing view already shows lastError — so the user sees
        // why this song was skipped instead of wondering where it went.
        // Set AFTER next(): loadCurrent clears lastError, so setting it
        // before next() would be wiped before the user ever sees it.
        let failedTitle = current?.title ?? "This track"
        let why: String
        if let e = error {
            let msg = e.localizedDescription.lowercased()
            if msg.contains("sign in") || msg.contains("bot") || msg.contains("confirm you're not") {
                why = "YouTube is blocking \(failedTitle) right now — skipped to the next song"
            } else if msg.contains("unavailable") || msg.contains("removed") || msg.contains("private") {
                why = "\(failedTitle) isn't available — skipped to the next song"
            } else {
                why = "Couldn't play \(failedTitle) — skipped to the next song"
            }
        } else {
            why = "Couldn't play \(failedTitle) — skipped to the next song"
        }
        let savedRepeat = repeatMode
        if savedRepeat == .one { repeatMode = .off }
        // Day 0: the player is giving up on this track and advancing.
        // Tag it auto_after_failure so a dead track never counts as a
        // user skip. (Runs BEFORE next(), which loads the new track
        // and clears the current one.)
        reportCompletion(source: "auto_after_failure")
        next(explicit: false)
        repeatMode = savedRepeat
        lastError = why
        // Build 156: the skip is announced, not silent -- toast
        // wherever the user is (DJ screen included), lastError
        // stays on Now Playing.
        ToastCenter.shared.show(why)
        publishNowPlaying(reloadWidget: true)
    }

    /// Connectivity came back after playback gave up offline:
    /// reload the held song at its position and play. Only when
    /// the listener never pressed pause -- a user pause clears
    /// awaitingConnectivity, so this never auto-plays over them.
    /// This is what Next/Previous was doing by hand.
    private func resumeAfterConnectivityRestored() {
        // Failed downloads retry themselves too (unless the user
        // paused the whole queue -- that choice stands).
        let downloads = DownloadStore.shared
        if !downloads.queuePaused {
            for item in downloads.failedItems { downloads.retry(item.videoId) }
        }
        // Bundle198 offline refill: reconnect tops the queue
        // horizon back up, re-warms lyrics for the whole queue
        // and nudges the download queue. Only songs the user
        // already queued/downloaded -- never auto-top-songs.
        downloads.nudgeQueue()
        ensureQueueHorizon(reason: "connectivity-restored")
        preloadLyricsAroundCurrent()
        guard awaitingConnectivity, !userStopped, current != nil,
              !isPlaying else { return }
        awaitingConnectivity = false
        consecutiveFailures = 0
        retryCount = 0
        midSongRetryCount = 0
        midSongRetrying = false
        midSongBackoffPending = false
        lastError = nil
        if position > 1 { pendingResumeAt = max(0, position - 1) }
        loadCurrent(autoplay: true)
    }

    /// Hold the position and retry a song that died mid-play until
    /// the audio is back (1.17dh). The position is never reset and
    /// the queue never advances from here: the song was playing, so
    /// the failure is the stream, not the song. Retries alternate
    /// the proxy and the direct URL — the proxy URL carries the
    /// stored session token, and rebuilding it from the same cookie
    /// can hand back the same dead token, so a stale-token death
    /// needs the token-free direct URL to escape it. Each attempt
    /// resumes 1s before the dropout point. After 6 attempts the
    /// player stops ON the song, holding the dropout position with
    /// a message; tapping play reloads it (see resume()).
    ///
    /// The 20s stuck-track watchdog cannot fight this: it only
    /// fires while position is still ~0, and a mid-song hold keeps
    /// the dropout position. Cold-start stalls keep the old
    /// handleFailure path, which still advances past a genuinely
    /// unplayable track.
    private func retryMidSongStall() {
        guard !userStopped, let track = current, let videoId = track.videoId else { return }
        guard position > 5 else { return }
        // One retry already queued: the detector fires every 12s of
        // frozen clock while a retry is in flight, so without this
        // the same stall would queue attempt after attempt.
        guard !midSongBackoffPending else { return }
        if midSongRetryCount >= midSongMaxRetries {
            // (FIX 8) The stream is dead and out of retries: offer the
            // YouTube sign-in while the listener is signed out.
            suggestYouTubeSignIn()
            midSongRetrying = false
            awaitingConnectivity = true
            isPlaying = false
            isLoading = false
            lastError = "Couldn't keep playing — tap play to try again"
            publishNowPlaying(reloadWidget: true)
            return
        }
        midSongRetryCount += 1
        midSongRetrying = true
        midSongBackoffPending = true
        midSongStallPosition = position
        // HOLD: the position stays exactly where the audio died.
        // The playhead is frozen there anyway; nothing here resets
        // it, and the retry resumes 1s before it.
        pendingResumeAt = max(0, position - 1)
        isPlaying = false
        isLoading = true
        publishNowPlaying(reloadWidget: true)
        let attempt = midSongRetryCount
        let trackId = track.id
        // Backoff grows with the attempt so a flapping source is not
        // hammered: 2s, 5s, then 10s. The detector's patience is 12s,
        // so the next attempt is always queued before it fires again.
        let backoff: UInt64 = UInt64([2, 5, 10, 10, 10, 10][min(attempt - 1, 5)]) * 1_000_000_000
        midSongStallTask?.cancel()
        midSongStallTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: backoff)
            guard let self, !Task.isCancelled else { return }
            self.midSongBackoffPending = false
            guard !self.userStopped, self.current?.id == trackId else { return }
            // Even attempts take the direct URL: the proxy just died
            // with a URL built from the stored session token, and
            // rebuilding it from the same cookie can hand back the
            // same dead token. The direct resolve needs no server
            // token at all. Odd attempts rebuild the proxy (the
            // token may have refreshed via an API call since, and
            // the proxy is the reliable path for this phone).
            if attempt % 2 == 0 {
                Task { [weak self] in
                    guard let self else { return }
                    if let direct = await OnDeviceResolver.resolve(videoId: videoId, quality: self.isDataSaver ? "low" : "high", title: track.title, artist: track.artist, durationSec: (track.durationMs ?? 0) / 1000) {
                        guard !self.userStopped, self.current?.id == trackId,
                              self.midSongRetryCount == attempt, self.midSongRetrying else { return }
                        self.resetStallClock()
                        self.setCurrentItem(url: direct.url, track: track, autoplay: true, headers: direct.headers)
                    } else {
                        // No direct URL: fall back to a fresh proxy
                        // item instead of leaving the song held.
                        guard !self.userStopped, self.current?.id == trackId else { return }
                        self.loadCurrent(autoplay: true)
                    }
                }
            } else {
                self.loadCurrent(autoplay: true)
            }
        }
    }

    // MARK: - Clock

    private func installTimeObserver() {
        if let timeObserver, let owner = timeObserverPlayer {
            owner.removeTimeObserver(timeObserver)
        }
        timeObserverPlayer = player
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                self.checkWidgetCommands()
                let seconds = time.seconds
                // RULE 1 (1.17dh): the duration only moves when audio
                // is CONFIRMED playing. Adopting the playhead
                // unconditionally let the bar count while the player
                // was stalled or failed but still claiming to play.
                // While unconfirmed the position HOLDS at the last
                // confirmed value — exactly where the sound stopped.
                // (1.17dp) The clock must never run past the displayed
                // total: the catalogue length is the song's length, and
                // the file/stream can be longer (a longer upload, a
                // trailing tail). Coping Mechanism showed 3:44 against
                // a 2:49 total because this line adopted the raw
                // playhead with no cap -- the rule was already stated
                // on catalogueDuration and never enforced here. The
                // track still advances on the audio's real end (the
                // end observer / crossfade), so a longer file's tail
                // plays out with the bar full instead of an impossible
                // time; the catalogue is never trusted to cut a song
                // short.
                if seconds.isFinite, self.isConfirmedPlaying {
                    let cap = self.duration > 0 ? self.duration : seconds
                    self.position = max(0, min(seconds, cap))
                }
                // A retry that worked: the song is really playing
                // again past the stall point, so this track's stall
                // history resets and the detector stops watching it
                // as a retry in flight.
                if self.midSongRetrying, self.isConfirmedPlaying,
                   self.position > self.midSongStallPosition + 10 {
                    self.midSongRetryCount = 0
                    self.midSongRetrying = false
                }
                // The track is really playing: clear the failure streak, so
                // one genuinely broken song can still be skipped later.
                if self.position > 5 { self.consecutiveFailures = 0 }
                self.updateCurrentLyricLine()
                // (du/153) SAFETY NET, repaired. The du/152 version could
                // never fire: it required isPlaying, but the tick sets
                // isPlaying=false the moment the player stops — and it
                // compared the capped position against the ITEM's duration,
                // which can be longer than the catalogue (so position never
                // reaches it). This version: if the player has actually
                // (du/154) The playhead sits at/near the DISPLAYED end and
                // hasn't moved for ~2s, and the user did not pause — the
                // track is done, advance. The "hasn't moved" guard is what
                // protects a long tail playing past the catalogue duration
                // (a tail advances the position, so lastAdvanceAt stays
                // fresh; a stuck track freezes it). No rate check: a stuck
                // track keeps the player "playing" (rate > 0) with a frozen
                // position, and requiring rate == 0 blocked the net in
                // exactly the case it exists for. Only fires when
                // DidPlayToEndTime hasn't already advanced (advancingFor).
                do {
                    let _end = self.duration
                    if _end > 5, self.position >= _end - 2, !self.userStopped,
                       self.advancingFor != self.current?.id {
                        let _now = Date()
                        if self.lastAdvanceAt.timeIntervalSince(_now) < -2.0 {
                            self.lastAdvanceAt = _now
                            self.advanceAfterEnd(endedTrackId: self.current?.id)
                        }
                    }
                }
                // A new track that plays silent while its time still counts
                // is a volume left at 0 by an interrupted fade (crossfade or
                // sleep timer). If the user did not mute it and no fade is
                // running, put the volume back instead of playing mute.
                // Widened 2026-12-23 (hiccup-then-mute): a stuck duck
                // sits at 7%/15% of exact, never exactly 0, so the
                // old == 0 guard never fired. Anything under half
                // the exact volume with no duck/fade legitimately
                // holding it is a lost restore -- put it back.
                if self.isPlaying, !self.muted, !self.isCrossfading, self.fadeTask == nil,
                   !self.djDucked, !self.otherAudioDucked,
                   self.djDuckFadeTask == nil,
                   self.player.volume < self.exactVolume * 0.5 {
                    self.player.volume = self.exactVolume
                }
                // Stall detector: a first-play stream that cannot keep
                // up goes silent while the clock runs. If the player is
                // waiting for data, or the clock has not moved at all,
                // for 10s while it claims to be playing, retry the track.
                // Runs while the player is meant to be playing — the
                // isPlaying flag alone would stop it the moment the
                // tick flips the flag off on a stall, and a retry in
                // flight must stay watched until it really plays.
                if (self.isPlaying || self.midSongRetrying || self.playbackIntent), !self.userStopped {
                    let waiting = self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                    if waiting {
                        if self.stalledSince == nil { self.stalledSince = Date() }
                    } else {
                        self.stalledSince = nil
                    }
                    // Frozen detection on the RAW playhead, never the
                    // catalogue-capped position: position pins at the
                    // catalogue duration while a longer file's tail
                    // still plays (Limerence file 11:36, song 5:48),
                    // so capped-position freeze falsely fired the
                    // safety net / stall detector at the cap. Raw
                    // seconds keep moving through the tail; only a
                    // genuinely stuck player freezes them.
                    let rawPos = seconds.isFinite ? seconds : self.position
                    if abs(rawPos - self.lastAdvancePosition) > 0.5 {
                        self.lastAdvancePosition = rawPos
                        self.lastAdvanceAt = Date()
                    }
                    // A cold song is a server-side download that can take
                    // most of a minute before the first byte; retrying at
                    // 10s only restarts that wait. Be patient until the song
                    // has actually started, strict once it is playing.
                    // Build 172: cold patience is the deadline
                    // owner's, not a second 30s stall clock stacked
                    // on top of it.
                    let patience: TimeInterval = self.position < 1
                        ? max(5, self.coldRemaining ?? 30) : 12
                    let stalled = (self.stalledSince.map { Date().timeIntervalSince($0) > patience } ?? false)
                        || Date().timeIntervalSince(self.lastAdvanceAt) > patience
                    if stalled, self.position < (self.catalogueDuration > 5 ? self.catalogueDuration - 2 : .greatestFiniteMagnitude) {
                        self.stalledSince = nil
                        self.lastAdvanceAt = Date()
                        self.lastAdvancePosition = seconds.isFinite ? seconds : self.position
                        // A stall partway through a song that was
                        // playing is a hold-and-retry, not a dead
                        // track: the mid-song path holds the position
                        // and retries in place. A stall before the
                        // song ever started keeps the old path, which
                        // advances past a genuinely unplayable track.
                        if self.position > 5 {
                            self.retryMidSongStall()
                        } else {
                            self.handleFailure(nil)
                        }
                    }
                }
                let itemDuration = self.player.currentItem?.duration.seconds ?? 0
                if itemDuration.isFinite, itemDuration > 0 {
                    // The catalogue (server) is the authority: the DB was
                    // fixed and the verify job keeps it right. A stream
                    // can be longer than the song (Limerence: file 11:36,
                    // song 5:48) and must never override it. Only when
                    // there is no catalogue do we trust the file alone.
                    // Catalogue only, full stop (build 122): the
                    // stream length never shrinks or grows the
                    // total. min(item, catalogue) was still
                    // measuring the stream -- a short/indefinite
                    // item duration collapsed the total under the
                    // playhead (bar full, audio still playing).
                    // SimpMusic/Auvalys pattern copied for END
                    // only: natural item end advances; display
                    // total here is catalogue, per Excel's rule.
                    self.duration = self.catalogueDuration > 2
                        ? self.catalogueDuration : 0
                    // Never learn/save/show the stream length when
                    // the catalogue is missing (build 90+): the
                    // server refresh supplies the only total.
                }
                let endAt = self.catalogueDuration > 5 ? self.catalogueDuration : itemDuration
                // Catalogue-cap end (build 122, Android parity): a
                // stream that runs well past the catalogue length
                // (longer upload / trailing tail) ends AT the
                // catalogue length -- the tail never plays and the
                // bar never sits full with audio continuing.
                // Raw playhead `seconds`, not the capped position.
                // Only when the item itself is known longer, so a
                // wrong-short catalogue never cuts a song whose
                // audio ends at/before it; natural DidPlayToEndTime
                // handles that case (SimpMusic end pattern).
                if self.catalogueDuration > 5, itemDuration.isFinite,
                   itemDuration > self.catalogueDuration + 3,
                   seconds.isFinite, seconds >= self.catalogueDuration - 0.25,
                   self.isConfirmedPlaying, !self.userStopped,
                   self.advancingFor != self.current?.id {
                    self.advanceAfterEnd(endedTrackId: self.current?.id)
                }
                // No advance at catalogue when item length unknown/shorter. The catalogue duration is wrong for
                // many tracks, so advancing when position reached it cut
                // songs off mid-play and "skipped" to the next track.
                // Only AVPlayerItemDidPlayToEndTime moves on, when the
                // audio actually finishes. (endAt stays: the prefetch
                // below uses it to warm the next track 30s before the end.)
                // Web crossfade: the next track starts on the second element
                // fade-seconds before this one ends, and the two volumes swap.
                // The total is the effective duration the player knows, not
                // the catalogue value alone: most catalogue rows have no
                // duration, so gating on catalogueDuration meant the
                // crossfade never fired for those songs at all.
                // (1.17dn) The crossfade fires on the AUDIO's own
                // duration, not the capped display duration: a
                // wrong-short catalogue/learned duration cut songs
                // off mid-play (the track "changed on its own").
                // The audio is the ground truth for when it ends --
                // the end observer already uses this principle. The
                // display keeps the catalogue length.
                // Bundle201: a far-shorter item than the
                // catalogue is a truncated stream; crossfading
                // at its end cuts the song past 1min. Trust
                // the catalogue then -- the natural end (and
                // its cut-short retry) owns the advance.
                let audioEnd = (self.catalogueDuration > 60
                                && itemDuration.isFinite && itemDuration > 5
                                && itemDuration < self.catalogueDuration - 30)
                    ? self.catalogueDuration
                    : ((itemDuration.isFinite && itemDuration > 0) ? itemDuration : self.duration)
                if self.autoMixOn, self.position >= audioEnd - 75 {
                    self.refreshAutoMixMeta()
                }
                let fadeSecs = self.effectiveFadeSeconds(audioEnd: audioEnd)
                let planStart = self.autoMixOn ? self.autoMixPlan.map { Double($0.outgoingStartMs) / 1000 } : nil
                let fadeTrigger = planStart ?? (audioEnd - fadeSecs)
                // Bundle191: trigger on RAW playhead, not catalogue-
                // capped position: when the stream is longer than the
                // catalogue row, position pins below fadeTrigger and
                // the blend never fired.
                let rawPos = seconds.isFinite ? seconds : self.position
                if !self.isCrossfading, fadeSecs > 0, audioEnd > 5,
                   audioEnd > fadeSecs + 5,
                   rawPos >= fadeTrigger, self.isPlaying,
                   self.repeatMode != .one,
                   self.index + 1 < self.queue.count {
                    self.beginCrossfade()
                }
                // Web prefetches the next file at dur-30 and tops the queue
                // up before it runs out, so the next song is already on the
                // server instead of starting a cold resolve at the last second.
                // (dt/150) The dur-30 warm-up runs even with Data
                // saver ON — the URL resolve costs no data, and the audio
                // pre-buffer is NOT gated either: crossfade needs the next
                // track buffered, and the stream is low-quality (96k) when
                // Data saver is on, so it still saves data. Without this,
                // a Data-saver-on session never had the next track ready
                // and the crossfade fell back to a cold proxy (~30s gap).
                if self.prefetchedFor != self.current?.id, endAt > 45, self.position >= endAt - (self.autoMixOn ? 75 : 30) {
                    self.prefetchedFor = self.current?.id
                    if self.index + 1 < self.queue.count {
                        self.prepareNextTwo()
                        if let nid = self.queue[self.index + 1].videoId {
                            // Resolve the direct URL now, in the background,
                            // so the next track starts at once instead of
                            // paying an on-device resolve gap.
                            let nextTrack = self.queue[self.index + 1]
                            Task {
                                let resolvedOpt = await OnDeviceResolver.resolve(videoId: nid, quality: self.isDataSaver ? "low" : "high", title: nextTrack.title, artist: nextTrack.artist, durationSec: (nextTrack.durationMs ?? 0) / 1000)
                                if resolvedOpt == nil {
                                    // Bundle191: failed prefetch resolve used to
                                    // poison the whole track (prefetchedFor set,
                                    // no direct URL, phoneFirst = no proxy fade).
                                    // Allow one retry closer to the end.
                                    print("[THEMIS-MIX] prefetch resolve failed, will retry")
                                    if self.position < endAt - 35 { self.prefetchedFor = nil }
                                }
                                if let resolved = resolvedOpt {
                                    self.prefetchedURLs[nid] = (resolved.url, resolved.headers)
                                    // Pre-buffer the next track on the idle
                                    // player NOW (24s before the crossfade),
                                    // so it has a real buffer by fade time
                                    // instead of starting on a sliver and
                                    // going mute for 2-3s. The player loads
                                    // the item once it is set, even paused.
                                    // Only when the idle player is actually
                                    // idle (not mid-crossfade) and the queue
                                    // has not moved on. (dt/150 fix) NOT
                                    // gated on Data saver: crossfade needs
                                    // the next track buffered, and the
                                    // stream is low-quality (96k) when Data
                                    // saver is on, so it still saves data.
                                    // (du/151) SINGLE WARM-UP: the track-start
                                    // warm-up already put this track's proxy item
                                    // on the idle player and let it buffer. Replacing
                                    // it here with a direct-URL item discards those
                                    // buffered bytes and downloads the track a
                                    // second time (the double-buffer data bug).
                                    // Only pre-buffer when nothing is buffered
                                    // yet for this track; the direct URL is
                                    // already stored in prefetchedURLs above for
                                    // loadCurrent / beginCrossfade to use.
                                    if !self.isCrossfading,
                                       self.prebufferedVid != nid,
                                       self.index + 1 < self.queue.count,
                                       self.queue[self.index + 1].videoId == nid {
                                        let asset = AVURLAsset(url: resolved.url, options: ["AVURLAssetHTTPHeaderFieldsKey": resolved.headers])
                                        self.idlePlayer.volume = 0
                                        let warmItem = AVPlayerItem(asset: asset)
                                        self.idlePlayer.replaceCurrentItem(with: warmItem)
                                        AudioTap.attach(to: warmItem, on: self.idlePlayer)
                                        self.prebufferedVid = nid
                                    }
                                }
                            }
                        }
                    } else if let seed = self.current?.videoId {
                        self.topUpRadio(seed: seed)
                    }
                }
                // The play state follows CONFIRMED playback, not the
                // bare timeControlStatus: a stalled or failed item can
                // report .playing while nothing comes out, and the
                // button must not show pause for silence. The latch
                // on the else branch matters: once the player has
                // genuinely stopped (end of queue, fail-fast stop)
                // the tick must not resurrect isLoading — only a
                // stall out of a playing state flips it.
                if self.isConfirmedPlaying {
                    self.isPlaying = true
                    self.isLoading = false
                    // Build 172: first confirmed audio closes the
                    // cold deadline with a measured start time.
                    if self.coldDiagGeneration != self.loadGeneration,
                       self.coldTrackId == self.current?.id,
                       self.position > 0.5, let load = self.loadStartedAt {
                        self.coldDiagGeneration = self.loadGeneration
                        PlaybackDiag.bump("cold-started")
                        PlaybackDiag.set("cold-start-ms",
                                         Int(Date().timeIntervalSince(load) * 1000))
                        self.coldOwnerTask?.cancel(); self.coldOwnerTask = nil
                        self.coldDeadlineAt = nil; self.coldTrackId = nil
                    }
                } else if self.isPlaying, !self.userStopped {
                    self.isPlaying = false
                    self.isLoading = true
                }
                self.tickCounter += 1
                if self.tickCounter % 4 == 0 { self.savePositionOnly() }
                if self.tickCounter % 8 == 0 { self.publishNowPlaying(reloadWidget: true) }
                if self.tickCounter % 120 == 0 { self.saveLastPlayed() }
                // Horizon 10 refill at 3 (queue edits can drop
                // upcoming mid-track): append seeded from current,
                // throttled, never clears existing upcoming.
                // Bundle 182: every queue kind, not radio only.
                // An explicit playlist/album tail refills too --
                // append-never-clear keeps the user's picks ahead.
                if self.tickCounter % 40 == 0, self.upcomingCount <= 3 {
                    self.ensureQueueHorizon(reason: "tick")
                }
            }
        }
    }

    // MARK: - Now playing

    var currentLyricLine: String?
    private var timedLyricLines: [(start: Double, text: String)] = []
    private var timedLyricsTrackId: String?
    /// Lockscreen lyrics: fetch timed lines once per track (reusing the
    /// availability cache), then the 0.25s tick keeps currentLyricLine
    /// on the line being sung and republishes Now Playing on change.
    func loadTimedLyrics(for track: Track) {
        timedLyricLines = []; currentLyricLine = nil; timedLyricsTrackId = track.id
        guard let vid = track.videoId else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            // preload() fetches the panel's variant and stores it
            // under the plain key too, so this read is the cache
            // the panel will hit -- no second fetch for the same
            // song (the old code fetched again on a cache miss
            // that check() had just failed on).
            await LyricsAvailability.shared.preload(track: track)
            let payload = LyricsAvailability.shared.payload(for: vid, translate: nil, meanings: false)
            guard self.timedLyricsTrackId == track.id, let payload else { return }
            self.timedLyricLines = payload.lines.map { (start: $0.startMs / 1000.0, text: $0.text) }.sorted { $0.start < $1.start }
            self.updateCurrentLyricLine()
        }
    }
    /// Lyrics preload, current + next (build 104). The current
    /// track loads in loadCurrent; this keeps the NEXT track's
    /// payload cached too, so a track change (or opening the
    /// panel on the new song) is instant instead of a provider
    /// chain wait. Cache + in-flight dedupe in
    /// LyricsAvailability make repeat calls free, so every queue
    /// edit that changes what is next can call this safely.
    func preloadLyricsAroundCurrent() {
        // Bundle197: current + next in PARALLEL, both enriched
        // (the panel's actual variant), never blocking playback.
        // Next used to preload plain-only, so when it started the
        // panel's meanings variant missed and spun (0:35 shot);
        // the plain payload is still stored alongside as the
        // instant fallback. Cache/in-flight dedupe makes repeat
        // calls on every queue refill/edit free.
        // Bundle198: prefetch lyrics for the WHOLE queue, not
        // just current+next -- any skip, shuffle or queue tap
        // lands on a song whose panel is already instant.
        // Current+next first in parallel (the imminent songs),
        // the rest sequentially at utility priority so a long
        // queue never hammers the provider chain or playback.
        // Cache + in-flight dedupe make repeat calls free.
        let upcoming = Array(queue.dropFirst(max(0, index)))
        guard !upcoming.isEmpty else { return }
        let head = Array(upcoming.prefix(2))
        let tail = Array(upcoming.dropFirst(2))
        Task {
            await withTaskGroup(of: Void.self) { group in
                for track in head {
                    group.addTask { await LyricsAvailability.shared.preload(track: track) }
                }
            }
        }
        guard !tail.isEmpty else { return }
        Task(priority: .utility) {
            for track in tail {
                await LyricsAvailability.shared.preload(track: track)
            }
        }
    }
    func updateCurrentLyricLine() {
        guard !timedLyricLines.isEmpty else { return }
        var line: String? = nil
        for l in timedLyricLines { if position >= l.start { line = l.text } else { break } }
        if line != currentLyricLine { currentLyricLine = line; publishNowPlaying() }
    }
    /// Lane D: end the lockscreen session outright -- animated
    /// wallpaper, static cover and player card all go, the
    /// user's own wallpaper comes back. Stored art objects are
    /// KEPT (they show nothing while the session is nil, the
    /// album guard in applyAnimatedArtwork + loadCurrent's
    /// clear stop them leaking under a different song, and an
    /// explicit play re-applies them at once instead of a
    /// blank sleeve). In-flight artwork installs may still
    /// land in storage; the publish/write gates below keep
    /// them off the lock screen until playback is intended.
    /// Idempotent: repeat calls do not re-report/reload.
    func clearNowPlayingSession() {
        let wasCleared = nowPlayingSessionCleared
        nowPlayingSessionCleared = true
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        if #available(iOS 13.0, *) {
            MPNowPlayingInfoCenter.default().playbackState = .stopped
        }
        NowPlayingStore.clear()
        ThemisKeychain.clearArtwork()
        guard !wasCleared else { return }
        // Stopped: clear the profile bubble on the server too.
        reportNowPlayingClearToServer()
        if lastWidgetTrackId != nil {
            lastWidgetTrackId = nil
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func publishNowPlaying(reloadWidget: Bool = false) {
        Task { @MainActor in self.syncLikeCommand() }
        // No song, or a session cleared on stop with no play
        // intended since: stay cleared. The second arm is the
        // Lane D hole -- the ended song is still `current`, so
        // any later publish (tick, artwork landing, queue edit)
        // used to rebuild its session and animated wallpaper.
        guard let track = current,
              !(nowPlayingSessionCleared && !playbackIntent) else {
            clearNowPlayingSession()
            return
        }
        nowPlayingSessionCleared = false
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyTitle] = track.displayTitle
        info[MPMediaItemPropertyArtist] = track.displayArtist
        if let album = track.album, !album.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if displayDuration > 0 { info[MPMediaItemPropertyPlaybackDuration] = displayDuration }
        // (1.17ds) The retry republish must use the LIVE player time,
        // not the cached position var (which the tick updates ~every
        // 2 s): a pause or scrub while a transcode finished would
        // otherwise jump the scrubber back.
        let liveElapsed = player.currentTime().seconds
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = (liveElapsed.isFinite && liveElapsed >= 0) ? liveElapsed : position
        // Lock screen rate must follow the real player, not the isPlaying
        // flag, or it says Playing while stalled / silent. Same
        // confirmed-playing condition as the in-app progress bar.
        info[MPNowPlayingInfoPropertyPlaybackRate] = isConfirmedPlaying ? 1.0 : 0.0
        info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = index
        info[MPNowPlayingInfoPropertyPlaybackQueueCount] = queue.count
        // Without these the system can treat the session as something other
        // than the app's own audio, and tapping it in Control Center does not
        // bring the app forward.
        if let line = currentLyricLine, !line.isEmpty { info[MPMediaItemPropertyLyrics] = line } else { info.removeValue(forKey: MPMediaItemPropertyLyrics) }
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        info[MPNowPlayingInfoPropertyIsLiveStream] = false
        // AssetURL must be the track's own audio file, never the server root.
        if let assetURL = (player.currentItem?.asset as? AVURLAsset)?.url {
            info[MPNowPlayingInfoPropertyAssetURL] = assetURL
        } else {
            info.removeValue(forKey: MPNowPlayingInfoPropertyAssetURL)
        }
        if let item = lastArtworkItem {
            // Built once per image in lastArtwork's didSet, reused here
            // on every publish (the tick publishes every 2s) instead of
            // rebuilt each time.
            info[MPMediaItemPropertyArtwork] = item
        } else {
            // Day 1: no art for this track yet. Removing the key does
            // NOT clear the lock screen -- iOS keeps the previous
            // track's sleeve cached under the new title ("Devon has
            // fakemink art"). Set the blank artwork instead: a new
            // artwork object forces the refresh, and the real cover
            // replaces it when loadArtwork finishes.
            info[MPMediaItemPropertyArtwork] = Self.blankArtwork
            // Build 172: a missing static cover must not strip a
            // known animated cover (same-album track change nils
            // lastArtwork briefly; removing the keys here was one
            // leg of the card/fullscreen race).
            if #available(iOS 26.0, *) {
                applyAnimatedArtwork(to: &info)
            }
        }
        if #available(iOS 26.0, *) {
            // Animated artwork, re-applied on every publish like the
            // static artwork above (see applyAnimatedArtwork).
            applyAnimatedArtwork(to: &info)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        if #available(iOS 13.0, *) {
            MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        }
        // Widget/server snapshot: catalogue duration only (never the
        // stream length -- extra duration), position clamped to it.
        let widgetDuration = displayDuration
        let widgetPosition = widgetDuration > 0
            ? min(max(position, 0), widgetDuration) : max(position, 0)
        NowPlayingStore.publish(title: track.title, artist: track.artist,
                                album: track.album, isPlaying: isPlaying,
                                position: widgetPosition, duration: widgetDuration,
                                videoId: track.videoId,
                                isLiked: LibraryState.shared.isLiked(track))
        // The widget cannot read the App Group (the free signing profile
        // has no App Groups), so report the now-playing state to the
        // server; the widget fetches it from there instead.
        let widgetChanged = reloadWidget && (track.id != lastWidgetTrackId || isPlaying != lastWidgetIsPlaying)
        if widgetChanged {
            lastWidgetTrackId = track.id
            lastWidgetIsPlaying = isPlaying
        }
        // Reload AFTER the report POST lands, never beside it: the
        // old order reloaded synchronously while the POST ran
        // detached, so the widget fetched the PREVIOUS track from
        // the server and its timeline policy froze that stale entry
        // (Winter/jutsu still showing after Thinking About You/VIXX).
        reportNowPlayingToServer(track: track, isPlaying: isPlaying,
                                 position: widgetPosition, duration: widgetDuration,
                                 reloadWidgetAfter: widgetChanged)
    }

    /// Fire-and-forget: tell the server what is playing so the home
    /// screen widget (which cannot read the App Group) can show it.
    /// Keyed by the device's identifierForVendor, which is the same
    /// value the widget extension sees, so no sign-in is needed.
    private func reportNowPlayingToServer(track: Track, isPlaying: Bool,
                                          position: Double, duration: Double,
                                          reloadWidgetAfter: Bool = false) {
        // Bundle198 private session: presence never leaves the
        // phone (profile bubble, Circle, widget server copy).
        if PrivateSession.suppressesSignals {
            if reloadWidgetAfter { WidgetCenter.shared.reloadAllTimelines() }
            return
        }
        guard let deviceId = UIDevice.current.identifierForVendor?.uuidString else {
            if reloadWidgetAfter { WidgetCenter.shared.reloadAllTimelines() }
            return
        }
        // Art goes up once per track, but only once it is actually in
        // hand FOR THIS TRACK. At a track change publish runs before
        // loadArtwork finishes (lastArtwork just reset to nil); the
        // old code marked the art sent anyway, so the cover never
        // reached the server and the widget fell back to placeholder
        // / previous art. loadArtwork re-reports when the cover lands.
        let artInHand = (lastArtworkTrackId == track.id) ? lastArtwork : nil
        let sendArt = track.id != lastReportedArtworkTrackId && artInHand != nil
        if sendArt { lastReportedArtworkTrackId = track.id }
        // Serve the widget art through the THEMIS server, not
        // YouTube's CDN: the widget extension reaches the server
        // reliably (the now-playing fetch works) but the raw CDN
        // cover evidently does not load there. /artwork serves the
        // cached cover fast. Fall back to the CDN URL if there is no
        // video id to ask the server for.
        let art: String?
        if let vid = track.videoId, !vid.isEmpty {
            art = "\(API.base.absoluteString)/artwork?video_id=\(vid)&size=320"
        } else {
            art = track.artURL(size: 320)?.absoluteString
        }
        // Embed the cover itself so the widget never has to download
        // an image: the extension evidently cannot pull one reliably,
        // even from the THEMIS server. Small JPEG (q0.7) keeps the
        // payload light. Capture lastArtwork before the detached task
        // (it cannot touch self); else fetch the art URL once here in
        // the app, where networking works.
        let embeddedArt = artInHand
        Task.detached(priority: .background) {
            guard let url = URL(string: "\(API.base.absoluteString)/nowplaying") else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let token = API.sessionToken() {
                req.setValue("themis_session=\(token)", forHTTPHeaderField: "Cookie")
            }
            req.timeoutInterval = 8
            var artB64: String?
            // Only on a track change. The else-if branch is deleted,
            // not kept: it re-downloaded the cover through
            // URLSession.shared (bypassing ImageStore) on every 2s
            // tick while lastArtwork was nil. If the art is not in
            // hand yet, the heartbeat carries the artwork URL and the
            // next track-change post carries the bytes.
            if sendArt, let img = embeddedArt, let data = img.jpegData(compressionQuality: 0.7) {
                artB64 = data.base64EncodedString()
            }
            let body: [String: Any] = [
                "device_id": deviceId,
                "title": track.title,
                "video_id": track.videoId ?? "",
                "artist": track.artist,
                "album": track.album as Any,
                "is_playing": isPlaying,
                "position": position,
                "duration": duration,
                "artwork": art as Any,
                "artwork_b64": artB64 as Any,
            ]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            _ = try? await URLSession.shared.data(for: req)
            if reloadWidgetAfter {
                await MainActor.run { WidgetCenter.shared.reloadAllTimelines() }
            }
        }
    }

    /// Tell the server playback stopped so the profile bubble clears
    /// immediately instead of waiting out its TTL.
    private func reportNowPlayingClearToServer() {
        guard let deviceId = UIDevice.current.identifierForVendor?.uuidString else { return }
        Task.detached(priority: .background) {
            guard let url = URL(string: "\(API.base.absoluteString)/nowplaying") else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let token = API.sessionToken() {
                req.setValue("themis_session=\(token)", forHTTPHeaderField: "Cookie")
            }
            req.timeoutInterval = 8
            req.httpBody = try? JSONSerialization.data(withJSONObject: [
                "device_id": deviceId, "title": "", "artist": "",
                "is_playing": false, "position": 0, "duration": 0])
            _ = try? await URLSession.shared.data(for: req)
        }
    }

    func loadArtwork(for track: Track) {
        artworkToken += 1
        let token = artworkToken
        // Bundle 185 instant art: synchronous cached seed (any
        // size) before the async HD fetch.
        if lastArtworkTrackId != track.id {
            // Bundle 186: largest cached first. 240-first seeded
            // the lockscreen with the row thumbnail and the still
            // video baked it in (I Wonder low-res, Dec 27).
            for candidate in [track.artURL(size: 1280), track.artURL(size: 768),
                              track.artURL(size: 480), track.artURL(size: 240)] + track.artFallbacks {
                if let hit = ImageStore.shared.cachedImage(for: candidate) {
                    lastArtwork = hit
                    lastArtworkTrackId = track.id
                    break
                }
            }
        }
        Task { [weak self] in
            var image: UIImage?
            // A VEVO upload playing must not carry VEVO art. If a
            // non-VEVO copy's thumbnail was remembered for this track
            // (the alternate that won was VEVO, or the primary is
            // VEVO), use that first. For a YouTube result whose channel
            // is VEVO, find a non-VEVO upload of the same song and use
            // its thumbnail instead.
            var firstURLs: [URL?] = []
            if let alt = self?.nonVevoArtwork[track.id] {
                firstURLs.append(URL(string: alt))
            } else if track.id.hasPrefix("yt:"),
                      track.artist.localizedCaseInsensitiveContains("vevo") {
                let yt = await OnDeviceResolver.search(query: track.title, limit: 8)
                if let alt = yt.first(where: { !$0.artist.localizedCaseInsensitiveContains("vevo") }),
                   let thumb = alt.thumbnailHD ?? alt.thumbnail {
                    firstURLs.append(URL(string: thumb))
                }
            }
            for url in firstURLs + [track.artURL(size: 1280) /* bundle 186: one HD still, cached; Low Data gates animated, not still res */,
                        track.thumbnailHD.flatMap(URL.init(string:)),
                        track.thumbnail.flatMap(URL.init(string:))] {
                if let u = url, let found = await ImageStore.shared.image(for: u) { image = found; break }
            }
            guard let self, token == self.artworkToken else { return }
            guard let image else {
                self.lastArtworkTrackId = nil
                // Still reload: this was the rescue reload after a
                // track change; without it a widget that fetched the
                // previous track stayed stale until its policy fired.
                WidgetCenter.shared.reloadAllTimelines()
                // Nothing found for this track: do not leave the previous
                // track's cover on the lock screen. Set the blank
                // artwork (removing the key leaves the old sleeve
                // cached on the lock screen).
                self.lastArtwork = nil
                // Lane D: a cleared session stays cleared.
                guard !(self.nowPlayingSessionCleared && !self.playbackIntent) else { return }
                var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                info[MPMediaItemPropertyArtwork] = Self.blankArtwork
                if #available(iOS 26.0, *) {
                    // A failed STATIC cover load never clears the
                    // animated keys (build 173: build 172 cleared
                    // them whenever no REAL shape was installed,
                    // which also nuked the rank-1 cover still and
                    // dropped the lock screen back to the square
                    // card). Re-apply whatever is installed.
                    self.applyAnimatedArtwork(to: &info)
                }
                MPNowPlayingInfoCenter.default().nowPlayingInfo = info
                return
            }
            self.lastArtwork = image
            self.lastArtworkTrackId = track.id
            // Lane D: cover stored for instant restore on play,
            // but a cleared session (queue ended / sign-out)
            // must not be rebuilt by a late cover landing --
            // no now-playing write, no server report.
            guard !(self.nowPlayingSessionCleared && !self.playbackIntent) else { return }
            var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
            // lastArtwork's didSet already built the item for this image.
            if let item = self.lastArtworkItem {
                info[MPMediaItemPropertyArtwork] = item
            }
            // A late cover load must not drop animation set meanwhile.
            if #available(iOS 26.0, *) {
                self.applyAnimatedArtwork(to: &info)
            }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
            NowPlayingStore.publishArtwork(image)
            // Bundle 186: HD landed after a provisional low-res
            // still was installed: re-bake the still from HD.
            // Upgrade-only inside; real animated rank-2 untouched.
            if #available(iOS 26.0, *),
               min(image.size.width, image.size.height) >= 768,
               self.animatedSquareRank < 2 || self.animatedTallRank < 2 {
                self.ensureCoverStillArtwork(for: track, cover: image)
            }
            // The cover just landed: send it to the server channel
            // now (the track-change report had no art yet) and only
            // then reload, so the widget fetches title+art together.
            if let cur = self.current, cur.id == track.id {
                self.reportNowPlayingToServer(track: cur, isPlaying: self.isPlaying,
                                              position: self.position,
                                              duration: self.displayDuration,
                                              reloadWidgetAfter: true)
            } else {
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }

    /// Re-apply (or remove) the current track's animated artwork keys in
    /// a now-playing dict about to be written. Every direct
    /// nowPlayingInfo write must go through this: a write that only
    /// carries the keys the getter returned silently drops the animation
    /// when the system does not hand the animated objects back (the tick
    /// publish did exactly that every 2s). Same artworkID every publish,
    /// so the system does not re-request the assets. No animated art for
    /// this track (or no static art to pair it with): the keys are
    /// removed, so a previous track's animation can never leak under
    /// the new title.
    @available(iOS 26.0, *)
    private func applyAnimatedArtwork(to info: inout [String: Any]) {
        // (du/151) Only set a key the system says it supports — the
        // documented pattern is to query supportedAnimatedArtworkKeys.
        // The system ignores an unsupported key, but gating here (the
        // single choke point every publish goes through) keeps the
        // now-playing info honest about what the device will use.
        let supported: Set<String>
        if #available(iOS 26.0, *) {
            supported = Set(MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys)
        } else {
            supported = []
        }
        // Build213: stored animated art belongs to ONE album.
        // Paths that change/clear/restore the current song
        // without loadCurrent (queue clear/remove, DJ restore,
        // cold restore, no-song publish) used to re-apply the
        // previous album's animation under whatever came next.
        // Only the current track's own album may show it.
        guard let cur = current,
              animatedAlbumKey == Self.animatedAlbumKey(for: cur) else {
            info.removeValue(forKey: MPNowPlayingInfoProperty1x1AnimatedArtwork)
            info.removeValue(forKey: MPNowPlayingInfoProperty3x4AnimatedArtwork)
            return
        }
        if let square = lastAnimatedSquare as? MPMediaItemAnimatedArtwork,
           supported.contains(MPNowPlayingInfoProperty1x1AnimatedArtwork) {
            info[MPNowPlayingInfoProperty1x1AnimatedArtwork] = square
        } else {
            info.removeValue(forKey: MPNowPlayingInfoProperty1x1AnimatedArtwork)
        }
        if let tall = lastAnimatedTall as? MPMediaItemAnimatedArtwork,
           supported.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork) {
            info[MPNowPlayingInfoProperty3x4AnimatedArtwork] = tall
        } else {
            info.removeValue(forKey: MPNowPlayingInfoProperty3x4AnimatedArtwork)
        }
    }

    /// iOS 26 lets a third-party app hand the system a short video to animate
    /// the lock-screen artwork, and the server already proxies Apple's own
    /// animated covers. The video has to be a local file, so it is exported
    /// once per release and reused from the cache.
    /// The lock screen keeps whatever animated artwork is in the now-playing
    /// info until it is replaced. A track with no motion cover, or one with
    /// only the square variant, used to inherit the previous song's animation
    /// under its own title — the "wrong song's art" on the lock screen.
    /// Real animated cover object (square 1:1 or tall 3:4).
    @available(iOS 26.0, *)
    private func makeAnimatedArtwork(id: String, preview: UIImage, url: URL) -> MPMediaItemAnimatedArtwork {
        MPMediaItemAnimatedArtwork(
            artworkID: id,
            previewImageRequestHandler: { _ in preview },
            videoAssetFileURLRequestHandler: { _ in url }
        )
    }

    /// Build 172 upgrade-only animated swap. Ranks: none 0, cover
    /// still 1, real animated 2. A still can fill an empty shape
    /// but can NEVER replace a real cover already known for this
    /// album -- that downgrade (still landing after/without the
    /// real swap, per track) is the card/fullscreen/card race
    /// introduced when the cover-still layer landed in build 167
    /// (c5cb915) after the Fluid removal in build 165 (e82e2ba).
    /// Returns true when something actually changed.
    @available(iOS 26.0, *)
    @discardableResult
    private func installAnimatedArtwork(key: String,
                                        square: Any?, squareRank: Int,
                                        tall: Any?, tallRank: Int,
                                        preview: UIImage? = nil,
                                        force: Bool = false) -> Bool {
        if animatedAlbumKey != key {
            animatedAlbumKey = key
            animatedSquareRank = 0; animatedTallRank = 0
            lastAnimatedSquare = nil; lastAnimatedTall = nil
        }
        var changed = false
        if let square, force || squareRank >= animatedSquareRank {
            if !force && squareRank < animatedSquareRank {
                PlaybackDiag.bump("anim-still-blocked-known")
            } else {
                lastAnimatedSquare = square
                animatedSquareRank = squareRank
                changed = true
            }
        } else if square != nil {
            PlaybackDiag.bump("anim-still-blocked-known")
        }
        if let tall, force || tallRank >= animatedTallRank {
            if !force && tallRank < animatedTallRank {
                PlaybackDiag.bump("anim-still-blocked-known")
            } else {
                lastAnimatedTall = tall
                animatedTallRank = tallRank
                changed = true
            }
        } else if tall != nil {
            PlaybackDiag.bump("anim-still-blocked-known")
        }
        if changed || preview != nil {
            var known = knownAnimated[key] ?? KnownAnimated()
            if animatedSquareRank >= known.squareRank {
                known.square = lastAnimatedSquare
                known.squareRank = animatedSquareRank
            }
            if animatedTallRank >= known.tallRank {
                known.tall = lastAnimatedTall
                known.tallRank = animatedTallRank
            }
            if let preview { known.preview = preview }
            knownAnimated[key] = known
            // Bundle 182: cap retained animated previews (each
            // is a decoded 1280px image, ~6.5MB). Unbounded,
            // a long session held one per album forever.
            while knownAnimated.count > 8 {
                guard let victim = knownAnimated.keys.first(
                    where: { $0 != key }) else { break }
                knownAnimated.removeValue(forKey: victim)
            }
        }
        return changed
    }

    /// Persisted motion payload per album key, so a cold launch on
    /// a known album installs the cached animated files at once
    /// instead of starting from the still and racing the fetch.
    private static let knownMotionPayloadsKey = "themis.knownMotionPayloads.v1"
    private func rememberMotionPayload(_ payload: MotionPayload, key: String) {
        guard payload.available,
              let data = try? JSONEncoder().encode(payload) else { return }
        var all = UserDefaults.standard.dictionary(
            forKey: Self.knownMotionPayloadsKey) as? [String: Data] ?? [:]
        all[key] = data
        if all.count > 60 { all.removeValue(forKey: all.keys.first ?? key) }
        UserDefaults.standard.set(all, forKey: Self.knownMotionPayloadsKey)
    }
    private func rememberedMotionPayload(key: String) -> MotionPayload? {
        guard let all = UserDefaults.standard.dictionary(
                forKey: Self.knownMotionPayloadsKey) as? [String: Data],
              let data = all[key] else { return nil }
        return try? JSONDecoder().decode(MotionPayload.self, from: data)
    }

    @available(iOS 26.0, *)
    private func clearStaleAnimatedArtwork() {
        lastAnimatedSquare = nil
        lastAnimatedTall = nil
        animatedSquareRank = 0
        animatedTallRank = 0
        animatedAlbumKey = nil
        // Build213: writing back an emptied dict kept a dead
        // now-playing session (and its animated wallpaper)
        // alive after a clear. No title = no song = nil.
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo,
              info[MPMediaItemPropertyTitle] != nil else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        info.removeValue(forKey: MPNowPlayingInfoProperty1x1AnimatedArtwork)
        info.removeValue(forKey: MPNowPlayingInfoProperty3x4AnimatedArtwork)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Polls for the finished server mp4 (1.17dr): /motion-art.mp4
    /// answers 202 {"status":"converting"} immediately and converts in
    /// a background job (the motion-nice patch), so one request is not
    /// enough -- a first play can outrun a niced convert. The download
    /// call returns nil quickly on a 202 (only a 200 is a video), so
    /// each poll is cheap; try every 15s for up to ~2 minutes. The
    /// whole loop is token-guarded, so a track change abandons it.
    /// (Was: one retry after 15s -- a convert taking longer than
    /// ~30s total left the track with no motion until the next play.)
    private func downloadMotionMP4(for key: String, mp4: URL, token: Int, trackId: String) async -> URL? {
        for attempt in 0..<8 {
            if let url = await AnimatedArtworkCache.shared.download(for: key, mp4: mp4) { return url }
            guard token == motionToken, current?.id == trackId else { return nil }
            if attempt < 7 {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
        return nil
    }

    /// One shape's local video file: the server mp4 first, the phone's
    /// own HLS export as the fallback. Shared by the square and tall
    /// keys so they can be fetched concurrently (see below).
    /// (1.17dr) Never the HLS export on cellular: downloading and
    /// re-encoding a raw Apple HLS stream on a metered connection is
    /// exactly the data use the gates exist to stop. On cellular the
    /// server mp4 is the only source; without one the track shows its
    /// static cover. The export is kept as the Wi-Fi fallback: it is
    /// the only path when the server has no mp4, and its output now
    /// logs why it is rejected instead of failing silently.
    private func localMotionVideo(for key: String, mp4: URL?, hls: URL?, token: Int, trackId: String) async -> URL? {
        if let mp4, let url = await self.downloadMotionMP4(for: key, mp4: mp4, token: token, trackId: trackId) {
            return url
        }
        guard !Connectivity.shared.isExpensive else { return nil }
        if let hls {
            return await AnimatedArtworkCache.shared.video(for: key, hls: hls)
        }
        return nil
    }

    /// (1.17ds, build 172 stable IDs) Background retry for a motion
    /// video that was not ready when the track started (first-hit
    /// server transcode). Tall (3:4, the fullscreen shape) is
    /// installed the moment it lands, without waiting for square;
    /// swaps are upgrade-only and the artworkID is stable per
    /// asset, so a retry can never downgrade or re-roll the ID.
    @available(iOS 26.0, *)
    private func retryAnimatedArtwork(for track: Track, key: String, payload: MotionPayload, preview: UIImage?, token: Int) {
        Task { [weak self] in
            guard let self, let preview else { return }
            for _ in 0..<2 {
                guard token == self.motionToken, self.current?.id == track.id else { return }
                async let tallLocal = self.localMotionVideo(for: key + "|tall", mp4: payload.mp4_tall, hls: payload.tall?.hls, token: token, trackId: track.id)
                async let squareLocal = self.localMotionVideo(for: key, mp4: payload.mp4, hls: payload.square?.hls, token: token, trackId: track.id)
                var tallPreview = preview.centerCropped(toAspect: 3.0 / 4.0)
                if let tallPosterURL = payload.tall?.poster.flatMap({ API.artURL(src: $0.absoluteString, size: 1280) }),
                   let tallPoster = await ImageStore.shared.image(for: tallPosterURL) {
                    tallPreview = tallPoster.centerCropped(toAspect: 3.0 / 4.0) // build 173: artURL square-crops; 3:4 key needs a 3:4 preview
                }
                if let localTall = await tallLocal,
                   token == self.motionToken, self.current?.id == track.id {
                    let asset = payload.mp4_tall ?? payload.tall?.hls ?? localTall
                    let tall = self.makeAnimatedArtwork(
                        id: Self.stableArtworkID(key: key, shape: "tall", asset: asset),
                        preview: tallPreview, url: localTall)
                    if self.installAnimatedArtwork(key: key, square: nil, squareRank: 0,
                                                   tall: tall, tallRank: 2,
                                                   preview: preview) {
                        PlaybackDiag.bump("anim-swapped")
                        PlaybackDiag.bump("anim-tall-first")
                        PlaybackDiag.noteResolve("ANIM", "retry swapped tall key=\(key)")
                        self.publishNowPlaying()
                    }
                }
                if let localSquare = await squareLocal,
                   token == self.motionToken, self.current?.id == track.id {
                    let asset = payload.mp4 ?? payload.square?.hls ?? localSquare
                    let square = self.makeAnimatedArtwork(
                        id: Self.stableArtworkID(key: key, shape: "square", asset: asset),
                        preview: preview, url: localSquare)
                    if self.installAnimatedArtwork(key: key, square: square, squareRank: 2,
                                                   tall: nil, tallRank: 0,
                                                   preview: preview) {
                        PlaybackDiag.bump("anim-swapped")
                        PlaybackDiag.noteResolve("ANIM", "retry swapped square key=\(key)")
                        self.publishNowPlaying()
                    }
                }
                if self.animatedTallRank == 2 && self.animatedSquareRank == 2 { return }
                guard token == self.motionToken, self.current?.id == track.id else { return }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }


    /// Day 1 motion speed, build 172: pre-warm the NEXT track's
    /// motion through the same deduped payload cache and the same
    /// gates as the real load (Moving Covers / Low Data / Data
    /// saver all block it -- the old prewarm ignored Low Data),
    /// remember the payload per album, and download the tall
    /// (fullscreen) file into the cache so the track change
    /// installs it at once instead of racing a download.
    private func prewarmMotion(for track: Track) {
        guard #available(iOS 26.0, *), AnimatedArt.shared.enabled,
              !motionGate.blocked,
              let apiURL = API.motionArtURL(artist: track.artist, album: track.album ?? "", title: track.title)
        else { return }
        let key = Self.animatedAlbumKey(for: track)
        Task { [weak self] in
            guard let payload = await MotionPayloadCache.shared.fetch(apiURL),
                  payload.available else { return }
            guard let self else { return }
            self.rememberMotionPayload(payload, key: key)
            if let mp4 = payload.mp4_tall {
                _ = await AnimatedArtworkCache.shared.download(for: key + "|tall", mp4: mp4)
            }
        }
    }

    // Day 1 build 2: alternate uploads. The server's alternate fallback
    // is wave-gated (it cannot resolve ANY upload during a wave), so the
    // phone tries the alternates itself when the primary upload fails.
    // A winning upload is remembered per track (UserDefaults) so the next
    // play goes straight to the copy that works instead of re-trying the
    // dead primary.
    private var winningUploads: [String: String] {
        // Build 177: v3 key invalidates every pre-177 winner once.
        // tryUploadIds stored winners with no title-identity check
        // (Dupe played Omo Ope audio, same artist/~duration), so
        // v2 winners cannot be trusted either. Only identity-gated
        // winners are remembered again.
        // Build 173: v2 key invalidates every pre-173 winner once.
        // Winners were remembered forever with no revalidation, so a
        // live/derivative copy that won under the old loose gate
        // (Moody Orange) kept playing after the gate was fixed.
        // Cost: one fresh primary resolve per track, then only
        // strict-gate winners are remembered again.
        get { (UserDefaults.standard.dictionary(forKey: "themis.winningUploads.v3") as? [String: String]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "themis.winningUploads.v3") }
    }

    /// Non-VEVO thumbnail URL per track (UserDefaults, persists like
    /// winningUploads). When a VEVO upload plays, its thumbnail carries
    /// the VEVO logo, so the artwork must come from another upload of
    /// the same song instead. Set when a VEVO upload wins (or the
    /// primary itself is VEVO) and a non-VEVO copy was found in the
    /// same YouTube search; loadArtwork tries it first.
    private var nonVevoArtwork: [String: String] {
        get { (UserDefaults.standard.dictionary(forKey: "themis.nonVevoArtwork") as? [String: String]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "themis.nonVevoArtwork") }
    }

    private func alternateUploads(for track: Track) async -> [String] {
        guard let url = URL(string: "\(API.base)/tracks/\(track.id)/uploads") else { return [] }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let uploads = json["uploads"] as? [String] else { return [] }
        return uploads
    }

    /// Try the track's alternate uploads in order (max 3). Returns true
    /// when an alternate resolved and is now playing.
    /// Two sources, in order: (1) catalogue duplicates from the server
    /// (pure DB, no wave gate); (2) a live YouTube search for the same
    /// song, so a track with NO catalogue duplicates still gets other
    /// uploads instead of skipping. The YouTube search is the phone-side
    /// one (user's own login), and it only runs when the duplicates are
    /// empty or all failed -- it never slows down the common case.
    private func tryAlternateUploads(for track: Track) async -> Bool {
        let uploads = await alternateUploads(for: track)
        if await tryUploadIds(uploads.prefix(3), for: track) { return true }
        // No duplicates, or every duplicate failed: find other uploads
        // of the same song on YouTube and try those. VEVO first: the
        // official video is the most reliable copy (rarely taken down,
        // full quality), so a VEVO result outranks any other upload.
        guard current?.id == track.id else { return false }
        let query = [track.title, track.artist].filter { !$0.isEmpty }.joined(separator: " ")
        let ytRaw = await OnDeviceResolver.search(query: query, limit: 10)
        // Duration gate: an alternate must be close to the track's known
        // length, or a wrong-length upload wins and sticks (90 Pc Nugget:
        // a 3:21 copy won for a 16:44 song). Unknown length never stands
        // in for a known one.
        var yt: [Track]
        if let known = track.durationMs {
            let tol = max(7000, known / 20)
            let matched = ytRaw.filter { cand in
                guard let ms = cand.durationMs else { return false }
                return abs(ms - known) <= tol
            }
            yt = matched
        } else {
            yt = ytRaw
        }
        // Build 173 strict gate (was: only the word "live" dropped,
        // no artist/title check, VEVO-then-search-order): every
        // candidate must pass OnDeviceResolver.altGateAccept --
        // duration, every title token, full derivative marker list,
        // artist/Topic/VEVO channel. Clean-title live/fan uploads
        // (Moody Orange) no longer pass. Unknown track duration =
        // no alternate from search (server duplicates already ran).
        if let known = track.durationMs, known > 0 {
            yt = yt.filter { cand in
                guard let ms = cand.durationMs else { return false }
                return OnDeviceResolver.altGateAccept(
                    candidateTitle: cand.title, candidateArtist: cand.artist,
                    candidateDurationSec: ms / 1000, title: track.title,
                    artist: track.artist, durationSec: known / 1000)
            }.sorted {
                OnDeviceResolver.altRank(
                    candidateTitle: $0.title, candidateArtist: $0.artist,
                    candidateDurationSec: ($0.durationMs ?? 0) / 1000,
                    durationSec: known / 1000)
                < OnDeviceResolver.altRank(
                    candidateTitle: $1.title, candidateArtist: $1.artist,
                    candidateDurationSec: ($1.durationMs ?? 0) / 1000,
                    durationSec: known / 1000)
            }
        } else {
            yt = []
        }
        let vevo = yt.filter { $0.artist.localizedCaseInsensitiveContains("vevo") }
        let rest = yt.filter { !$0.artist.localizedCaseInsensitiveContains("vevo") }
        // If the primary video itself is a VEVO upload and it failed,
        // other VEVO copies will likely fail the same way (same channel,
        // same restrictions) -- try non-VEVO first. Otherwise VEVO
        // first, as before: the official video is the most reliable copy.
        let primaryIsVevo = yt.first(where: { $0.videoId == track.videoId })?.artist.localizedCaseInsensitiveContains("vevo") == true
        let ordered = primaryIsVevo ? (rest + vevo) : (vevo + rest)
        let ytIds = ordered.compactMap { $0.videoId }.filter { $0 != track.videoId }
        let won = await tryUploadIds(ytIds.prefix(5), for: track)
        // A VEVO upload playing must not carry VEVO art: its thumbnail
        // has the VEVO logo. When the primary itself is VEVO, or the
        // upload that won is VEVO, remember a non-VEVO copy's thumbnail
        // for this track so the artwork comes from another upload.
        if won || primaryIsVevo {
            let winner = winningUploads[track.id]
            let vevoIds = Set(vevo.compactMap { $0.videoId })
            if primaryIsVevo || (winner != nil && vevoIds.contains(winner!)) {
                if let alt = rest.first, let thumb = alt.thumbnailHD ?? alt.thumbnail {
                    var map = nonVevoArtwork
                    map[track.id] = thumb
                    nonVevoArtwork = map
                }
            }
        }
        return won
    }

    /// Try a list of upload ids in order; play the first one that
    /// resolves and remember it as this track's winning upload.
    private func tryUploadIds(_ ids: some Collection<String>, for track: Track) async -> Bool {
        for (i, altId) in ids.enumerated() {
            guard current?.id == track.id else { return false }
            if i > 0 { try? await Task.sleep(nanoseconds: 500_000_000) }
            guard let direct = await OnDeviceResolver.resolve(videoId: altId, quality: isDataSaver ? "low" : "high", title: track.title, artist: track.artist, durationSec: (track.durationMs ?? 0) / 1000) else { continue }
            // (build 64, ShadeTube scored-match gate) The resolved
            // video must BE this song: length within max(7s, 5%) of
            // the catalogue length, and no live/remix/slowed/sped/
            // cover marker the track itself does not carry. A
            // 16-minute compilation for a 3:21 song (90 Pc Nugget)
            // and a live take at studio length (Moody Orange) both
            // used to win here and stick as the remembered upload.
            if let known = track.durationMs, known > 0, direct.durationSec > 0 {
                let tol = max(7, known / 1000 / 20)
                if abs(direct.durationSec - known / 1000) > tol { continue }
            }
            // Build 173: full marker list, word-boundary (was a
            // 10-marker substring check), plus resolved author must
            // be the artist/Topic/VEVO when the server/search gave
            // us an id we could not gate before resolving.
            if OnDeviceResolver.derivativeMarkers.contains(where: {
                OnDeviceResolver.hasDerivativeMarker(direct.title, $0)
                    && !OnDeviceResolver.hasDerivativeMarker(track.title, $0)
            }) { continue }
            // Build 177: resolved title must be this song (zero
            // token overlap = different song: Dupe vs Omo Ope).
            // Server duplicates were never title-checked here.
            if !OnDeviceResolver.identityAccept(resolvedTitle: direct.title,
                                               title: track.title) {
                PlaybackDiag.bump("wrong-audio-blocked")
                continue
            }
            if !direct.author.isEmpty, !track.artist.isEmpty {
                let author = direct.author.lowercased()
                let wantArtist = track.artist.lowercased()
                if !author.contains(wantArtist) && !author.contains("vevo") {
                    continue
                }
            }
            guard current?.id == track.id else { return false }
            var wins = winningUploads
            wins[track.id] = altId
            winningUploads = wins
            resetStallClock()
            retryCount = 0
            consecutiveFailures = 0
            setCurrentItem(url: direct.url, track: track, autoplay: true, headers: direct.headers)
            return true
        }
        return false
    }

    private func loadAnimatedArtwork(for track: Track) {
        motionToken += 1
        let token = motionToken
        guard #available(iOS 26.0, *) else { return }
        let key = Self.animatedAlbumKey(for: track)
        // Gates, explicit (build 172): Moving Covers off, system
        // Low Data, app Low Data, or Data saver each block the
        // animated download; the cover still fills the lock screen
        // and the diag names WHICH gate, not just "blocked".
        guard AnimatedArt.shared.enabled, !motionGate.blocked else {
            PlaybackDiag.bump("anim-still-gate")
            if !AnimatedArt.shared.enabled { PlaybackDiag.bump("anim-gate-moving") }
            if motionGate.systemLowData { PlaybackDiag.bump("anim-gate-systemlow") }
            if motionGate.appLowData { PlaybackDiag.bump("anim-gate-applow") }
            if motionGate.dataSaver { PlaybackDiag.bump("anim-gate-datasaver") }
            if motionGate.lowPower { PlaybackDiag.bump("anim-gate-lowpower") }
            PlaybackDiag.noteResolve("ANIM",
                "still: gate movingCovers=\(AnimatedArt.shared.enabled) systemLow=\(motionGate.systemLowData) appLow=\(motionGate.appLowData) dataSaver=\(motionGate.dataSaver)")
            ensureCoverStillArtwork(for: track, force: true)
            return
        }
        // Known album, known real cover: install at once, before
        // any fetch. This is the deterministic same-album path --
        // track 2..n on an album never start from the card/still
        // and race a refetch (build 172; the per-track clear +
        // refetch + fresh-ID swap was the Dec 24 inconsistency).
        if let known = knownAnimated[key],
           known.squareRank == 2 || known.tallRank == 2 {
            if installAnimatedArtwork(key: key,
                                      square: known.square, squareRank: known.squareRank,
                                      tall: known.tall, tallRank: known.tallRank,
                                      preview: known.preview) {
                PlaybackDiag.bump("anim-reused")
                PlaybackDiag.noteResolve("ANIM",
                    "reused known square=\(known.squareRank) tall=\(known.tallRank) key=\(key)")
            }
            if let preview = known.preview, lastArtworkTrackId != track.id {
                lastArtwork = preview
                lastArtworkTrackId = track.id
            }
            publishNowPlaying()
            if known.squareRank == 2 && known.tallRank == 2 { return }
            // One shape still missing: fall through to fetch only
            // the missing shape; the known shape stays installed.
        }
        // Build 173 still-first (Excel Dec 25: Tems + Moody Orange
        // square card on build 172): the cover still used to install
        // only AFTER the payload fetch / mp4 download resolved
        // (fetchfail/nocover/videopending/oneshape), so a slow or
        // converting animated cover left the lock screen as the
        // small square card for minutes -- and forever when the
        // poster preview fetch failed. Fill both shapes with the
        // still NOW, in parallel; install is upgrade-only, so a
        // real tall/square replaces it the moment it lands and a
        // known real shape is never downgraded.
        if animatedSquareRank < 2 || animatedTallRank < 2 {
            PlaybackDiag.bump("anim-still-first")
            ensureCoverStillArtwork(for: track)
        }
        guard let apiURL = API.motionArtURL(artist: track.artist, album: track.album ?? "", title: track.title) else {
            PlaybackDiag.bump("anim-still-nourl")
            ensureCoverStillArtwork(for: track)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            // Cold launch on a remembered album: install the cached
            // files from the persisted payload before any network
            // fetch, so the first track is deterministic too.
            if self.animatedTallRank < 2 && self.animatedSquareRank < 2,
               let remembered = self.rememberedMotionPayload(key: key),
               remembered.available {
                await self.installFromCachedFiles(payload: remembered,
                                                  key: key, track: track,
                                                  token: token)
                guard token == self.motionToken, self.current?.id == track.id else { return }
                if self.animatedSquareRank == 2 && self.animatedTallRank == 2 { return }
            }
            // Deduped + cached payload fetch (MotionPayloadCache):
            // same album / prewarm / in-app share one request.
            // Retry a failed fetch: a cold server scrape routinely
            // outlasts one timeout, and a failed fetch is NOT "no
            // animated cover". A definitive available==false is
            // cached by the payload cache and not retried here.
            var payload: MotionPayload?
            for _ in 0..<3 {
                payload = await MotionPayloadCache.shared.fetch(apiURL)
                if payload != nil { break }
                guard token == self.motionToken, self.current?.id == track.id else { return }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
            guard let payload else {
                PlaybackDiag.bump("anim-still-fetchfail")
                if token == self.motionToken, self.current?.id == track.id {
                    self.ensureCoverStillArtwork(for: track)
                }
                return
            }
            guard payload.available, payload.square != nil || payload.tall != nil else {
                PlaybackDiag.bump("anim-still-nocover")
                if token == self.motionToken, self.current?.id == track.id {
                    self.ensureCoverStillArtwork(for: track)
                }
                return
            }
            self.rememberMotionPayload(payload, key: key)
            PlaybackDiag.bump("anim-found")
            let posterURL = (payload.square?.poster ?? payload.tall?.poster).flatMap {
                API.artURL(src: $0.absoluteString, size: 1280)
            }
            var preview = self.knownAnimated[key]?.preview
            if preview == nil { preview = await ImageStore.shared.image(for: posterURL) }
            if preview == nil { preview = await ImageStore.shared.image(for: track.artURL(size: 1280) /* bundle 186: one HD still, cached; Low Data gates animated, not still res */) }
            if preview == nil { preview = await ImageStore.shared.image(for: track.thumbnailHD.flatMap(URL.init(string:))) }
            if preview == nil { preview = await ImageStore.shared.image(for: track.thumbnail.flatMap(URL.init(string:))) }
            guard token == self.motionToken, self.current?.id == track.id else { return }
            if let preview {
                self.lastArtwork = preview
                self.lastArtworkTrackId = track.id
            }
            // Poster publish WITHOUT clearing animated keys: the
            // old code nilled both shapes here, downgrading a
            // known animated album to the card while the video
            // re-downloaded. Upgrade-only from here on.
            self.publishNowPlaying()
            if let preview, !(self.nowPlayingSessionCleared && !self.playbackIntent) {
                NowPlayingStore.publishArtwork(preview)
            }
            guard let preview else {
                // Build 173: no poster preview used to abandon the
                // track with NO still and NO retry (square card for
                // the whole song). The still path fetches its own
                // cover; the payload stays remembered for next play.
                PlaybackDiag.bump("anim-still-failed")
                PlaybackDiag.noteResolve("ANIM", "still: no preview key=\(key)")
                self.ensureCoverStillArtwork(for: track)
                return
            }
            var tallPreview = preview.centerCropped(toAspect: 3.0 / 4.0)
            if let tallPosterURL = payload.tall?.poster.flatMap({ API.artURL(src: $0.absoluteString, size: 1280) }),
               let tallPoster = await ImageStore.shared.image(for: tallPosterURL) {
                tallPreview = tallPoster.centerCropped(toAspect: 3.0 / 4.0) // build 173: artURL square-crops; 3:4 key needs a 3:4 preview
            }
            guard token == self.motionToken, self.current?.id == track.id else { return }
            // Tall first: the 3:4 shape is the fullscreen lock
            // screen. Install it the moment it lands; square
            // follows. Neither waits for the other, and a missing
            // shape is filled with the cover still only where the
            // real shape is absent (never over a known real one).
            async let tallLocal = self.localMotionVideo(for: key + "|tall", mp4: payload.mp4_tall, hls: payload.tall?.hls, token: token, trackId: track.id)
            async let squareLocal = self.localMotionVideo(for: key, mp4: payload.mp4, hls: payload.square?.hls, token: token, trackId: track.id)
            var gotReal = false
            if let localTall = await tallLocal,
               token == self.motionToken, self.current?.id == track.id {
                gotReal = true
                let asset = payload.mp4_tall ?? payload.tall?.hls ?? localTall
                let tall = self.makeAnimatedArtwork(
                    id: Self.stableArtworkID(key: key, shape: "tall", asset: asset),
                    preview: tallPreview, url: localTall)
                if self.installAnimatedArtwork(key: key, square: nil, squareRank: 0,
                                               tall: tall, tallRank: 2,
                                               preview: preview) {
                    PlaybackDiag.bump("anim-fetched")
                    PlaybackDiag.bump("anim-swapped")
                    PlaybackDiag.bump("anim-tall-first")
                    PlaybackDiag.noteResolve("ANIM", "swapped tall key=\(key)")
                    self.publishNowPlaying()
                }
            }
            if let localSquare = await squareLocal,
               token == self.motionToken, self.current?.id == track.id {
                gotReal = true
                let asset = payload.mp4 ?? payload.square?.hls ?? localSquare
                let square = self.makeAnimatedArtwork(
                    id: Self.stableArtworkID(key: key, shape: "square", asset: asset),
                    preview: preview, url: localSquare)
                if self.installAnimatedArtwork(key: key, square: square, squareRank: 2,
                                               tall: nil, tallRank: 0,
                                               preview: preview) {
                    PlaybackDiag.bump("anim-fetched")
                    PlaybackDiag.bump("anim-swapped")
                    PlaybackDiag.noteResolve("ANIM", "swapped square key=\(key)")
                    self.publishNowPlaying()
                }
            }
            guard token == self.motionToken, self.current?.id == track.id else { return }
            if !gotReal {
                PlaybackDiag.bump("anim-still-videopending")
                // Video not ready (first-hit transcode), not absent:
                // still fills only empty shapes, retry keeps going
                // and swaps upgrade-only when it lands.
                self.ensureCoverStillArtwork(for: track, cover: preview)
                guard token == self.motionToken, self.current?.id == track.id else { return }
                self.retryAnimatedArtwork(for: track, key: key, payload: payload, preview: preview, token: token)
                return
            }
            // One real shape only: fill the missing shape with the
            // cover still so the lock screen keeps its fullscreen
            // pairing; the real shape is untouched.
            if self.animatedSquareRank < 2 || self.animatedTallRank < 2 {
                PlaybackDiag.bump("anim-still-oneshape")
                self.ensureCoverStillArtwork(for: track, cover: preview)
            }
        }
    }

    /// Install real animated shapes from already-cached local
    /// files for a remembered payload (cold launch, known album).
    /// No network: poster from ImageStore cache/fetch, files from
    /// AnimatedArtworkCache validation only.
    @available(iOS 26.0, *)
    private func installFromCachedFiles(payload: MotionPayload, key: String,
                                        track: Track, token: Int) async {
        let posterURL = (payload.square?.poster ?? payload.tall?.poster).flatMap {
            API.artURL(src: $0.absoluteString, size: 1280)
        }
        var preview = await ImageStore.shared.image(for: posterURL)
        if preview == nil { preview = await ImageStore.shared.image(for: track.artURL(size: 1280)) }
        guard let preview, token == motionToken, current?.id == track.id else { return }
        var tallPreview = preview.centerCropped(toAspect: 3.0 / 4.0)
        if let tallPosterURL = payload.tall?.poster.flatMap({ API.artURL(src: $0.absoluteString, size: 1280) }),
           let tallPoster = await ImageStore.shared.image(for: tallPosterURL) {
            tallPreview = tallPoster.centerCropped(toAspect: 3.0 / 4.0) // build 173: artURL square-crops; 3:4 key needs a 3:4 preview
        }
        guard token == motionToken, current?.id == track.id else { return }
        if let localTall = await AnimatedArtworkCache.shared.cachedFile(for: key + "|tall") {
            let asset = payload.mp4_tall ?? payload.tall?.hls ?? localTall
            let tall = makeAnimatedArtwork(
                id: Self.stableArtworkID(key: key, shape: "tall", asset: asset),
                preview: tallPreview, url: localTall)
            if installAnimatedArtwork(key: key, square: nil, squareRank: 0,
                                      tall: tall, tallRank: 2, preview: preview) {
                PlaybackDiag.bump("anim-reused")
                PlaybackDiag.bump("anim-tall-first")
                lastArtwork = preview
                lastArtworkTrackId = track.id
                publishNowPlaying()
            }
        }
        if let localSquare = await AnimatedArtworkCache.shared.cachedFile(for: key) {
            let asset = payload.mp4 ?? payload.square?.hls ?? localSquare
            let square = makeAnimatedArtwork(
                id: Self.stableArtworkID(key: key, shape: "square", asset: asset),
                preview: preview, url: localSquare)
            if installAnimatedArtwork(key: key, square: square, squareRank: 2,
                                      tall: nil, tallRank: 0, preview: preview) {
                PlaybackDiag.bump("anim-reused")
                publishNowPlaying()
            }
        }
    }


    /// Square + tall cover-still artwork objects for a track
    /// (build 167): the track's own cover crop-filled to each
    /// shape and encoded on the phone as a still video. Nil
    /// when either encode fails -- both keys or neither, the
    /// proven pairing.
    @available(iOS 26.0, *)
    private func coverStillArtworks(for track: Track, cover: UIImage)
        async -> (square: MPMediaItemAnimatedArtwork?, tall: MPMediaItemAnimatedArtwork?) {
        // Build 200: shapes independent, tall (fullscreen) first.
        // Both-or-neither meant one failed square encode killed
        // the tall fullscreen shape too.
        let srcPx = Int(min(cover.size.width, cover.size.height))
        let key = Self.animatedAlbumKey(for: track)
        var tall: MPMediaItemAnimatedArtwork?
        if let tallStill = CoverStillVideo.still(for: cover, aspect: 0.75),
           let tallURL = await CoverStillVideo.url(for: tallStill, key: "cover-tall-v2-\(srcPx)-\(track.id)") {
            tall = makeAnimatedArtwork(id: Self.stableArtworkID(key: key, shape: "still-tall", asset: tallURL), preview: tallStill, url: tallURL)
        }
        var square: MPMediaItemAnimatedArtwork?
        if let squareStill = CoverStillVideo.still(for: cover, aspect: 1.0),
           let squareURL = await CoverStillVideo.url(for: squareStill, key: "cover-square-v2-\(srcPx)-\(track.id)") {
            square = makeAnimatedArtwork(id: Self.stableArtworkID(key: key, shape: "still-square", asset: squareURL), preview: squareStill, url: squareURL)
        }
        return (square, tall)
    }

    /// Build 200 entry point: independent still token, so gate
    /// flips / animated reloads (motionToken) cannot cancel the
    /// fullscreen still. Upgrade-only install inside.
    @available(iOS 26.0, *)
    private func ensureCoverStillArtwork(for track: Track, cover: UIImage? = nil, force: Bool = false) {
        coverStillToken += 1
        let token = coverStillToken
        Task { [weak self] in
            await self?.setCoverStillArtwork(for: track, token: token, cover: cover, force: force)
        }
    }

    /// Full-screen lock-screen art for a track with no real
    /// tall animated cover (build 167, Excel: "What happened to
    /// full screen art?"). Build 165 removed the experimental
    /// Fluid still layer on his order; that layer was also what
    /// filled the lock screen for tracks without an Apple
    /// animated cover, so those tracks shrank to the small
    /// square card. This is the same full-screen delivery with
    /// the generated art gone: the track's own cover, static,
    /// through the 3:4 key. In-app art is untouched (lastArtwork
    /// stays the real square cover), and a real animated cover
    /// always replaces these keys when its load finishes.
    @available(iOS 26.0, *)
    private func setCoverStillArtwork(for track: Track, token: Int, cover knownCover: UIImage? = nil, force: Bool = false) async {
        guard token == coverStillToken, current?.id == track.id else { return }
        // Build 172: with both real shapes known for this album a
        // still is a downgrade and never installs (force is only
        // the gate-closed path, where still is the correct state).
        if !force, animatedAlbumKey == Self.animatedAlbumKey(for: track),
           animatedSquareRank == 2, animatedTallRank == 2 {
            PlaybackDiag.bump("anim-still-blocked-known")
            return
        }
        // Reuse the cover loadArtwork already chose for this
        // track when it has landed: it carries the non-VEVO art
        // choice, which a fresh thumbnail fetch would undo.
        var cover = knownCover
        if cover == nil, lastArtworkTrackId == track.id { cover = lastArtwork }
        // Bundle 186: a small reused seed (240 row / 320 low-data)
        // must not bake the fullscreen still. Fetch the one HD
        // still (cached after); keep the seed only if that fails.
        if let c = cover, min(c.size.width, c.size.height) < 768,
           let hd = await ImageStore.shared.image(for: track.artURL(size: 1280)),
           min(hd.size.width, hd.size.height) > min(c.size.width, c.size.height) {
            cover = hd
        }
        if cover == nil, let alt = nonVevoArtwork[track.id] {
            cover = await ImageStore.shared.image(for: URL(string: alt))
        }
        if cover == nil { cover = await ImageStore.shared.image(for: track.artURL(size: 1280) /* bundle 186: one HD still, cached; Low Data gates animated, not still res */) }
        if cover == nil { cover = await ImageStore.shared.image(for: track.thumbnailHD.flatMap(URL.init(string:))) }
        if cover == nil { cover = await ImageStore.shared.image(for: track.thumbnail.flatMap(URL.init(string:))) }
        guard let cover, token == coverStillToken, current?.id == track.id else {
            // Build 173: a failed still must not clear whatever is
            // already installed (build 172 clearStale here nuked a
            // rank-1 still / one real shape back to the square
            // card). Leave the keys; diag says why.
            if token == coverStillToken, current?.id == track.id {
                PlaybackDiag.bump("anim-still-failed")
                PlaybackDiag.noteResolve("ANIM", "still: no cover")
            }
            return
        }
        let stills = await coverStillArtworks(for: track, cover: cover)
        guard stills.tall != nil || stills.square != nil,
              token == coverStillToken, current?.id == track.id else {
            if token == coverStillToken, current?.id == track.id {
                PlaybackDiag.bump("anim-still-failed")
                PlaybackDiag.noteResolve("ANIM", "still: encode failed")
            }
            return
        }
        // Upgrade-only install: fills empty shapes, never replaces
        // a real shape (force only from the gate-closed path).
        let key = Self.animatedAlbumKey(for: track)
        installAnimatedArtwork(key: key,
                               square: stills.square.map { $0 as Any }, squareRank: 1,
                               tall: stills.tall.map { $0 as Any }, tallRank: 1,
                               force: force)
        // Lane D: installed in storage; a cleared session
        // stays off the lock screen until play is intended.
        guard !(nowPlayingSessionCleared && !playbackIntent) else { return }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        if let item = lastArtworkItem {
            info[MPMediaItemPropertyArtwork] = item
        }
        applyAnimatedArtwork(to: &info)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // MARK: - Remote commands

    private func registerRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        // Build215: a system stop (Control Centre / accessory)
        // ends the session outright -- animated wallpaper art
        // must not persist after playback stops. Pause keeps
        // the fullscreen art; stop clears it like queue-end.
        center.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.pause()
                self.playbackIntent = false
                self.clearNowPlayingSession()
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(event.positionTime) }
            return .success
        }
        // The lockscreen like button: Apple Music shows a star there
        // that adds the song to favourites; for THEMIS it is a heart
        // that adds it to Liked Songs. Enabling likeCommand is what
        // makes the system draw the button at all.
        // Bundle203: name it (Spotify-like heart on the lock
        // screen / Control Centre where iOS draws feedback
        // commands) and keep dislike off so only the heart
        // shows. iOS decides placement; the widget heart below
        // is the guaranteed surface.
        center.likeCommand.localizedTitle = "Like"
        center.dislikeCommand.isEnabled = false
        center.likeCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let track = self?.current else { return }
                await LibraryState.shared.toggleLike(track)
                self?.syncLikeCommand()
            }
            return .success
        }
    }

    /// Keep the lockscreen like (heart) button in sync with the current
    /// track: filled when liked, outline when not. Called on track
    /// change (publishNowPlaying), after a lockscreen like, and after
    /// any in-app like toggle. Main actor because LibraryState is.
    @MainActor
    func syncLikeCommand() {
        let center = MPRemoteCommandCenter.shared()
        if let track = current {
            center.likeCommand.isEnabled = true
            center.likeCommand.isActive = LibraryState.shared.isLiked(track)
        } else {
            center.likeCommand.isEnabled = false
            center.likeCommand.isActive = false
        }
        // Bundle203: keep the widget heart honest too -- flip
        // the snapshot's liked flag and reload timelines, so a
        // like from anywhere (app, lock screen, widget) shows
        // everywhere without waiting for the next publish tick.
        if var snap = NowPlayingSnapshot.load() {
            let liked = current.map { LibraryState.shared.isLiked($0) } ?? false
            if snap.isLiked != liked {
                snap.isLiked = liked
                NowPlayingSnapshot.save(snap)
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }
}

// MARK: - Animated artwork support

struct MotionAsset: Codable {
    let hls: URL?
    let poster: URL?
}

struct MotionPayload: Codable {
    let available: Bool
    let square: MotionAsset?
    let tall: MotionAsset?
    /// The server-converted mp4 for this release (see /motion-art.mp4), when
    /// the server serves one. Absent on older servers; the HLS export below
    /// is the fallback then.
    let mp4: URL?
    /// The same, for the tall (3:4) variant the lock screen's full-screen
    /// animation uses. Absent on older servers.
    let mp4_tall: URL?

    static func fetch(_ url: URL) async -> MotionPayload? {
        var request = URLRequest(url: url)
        // 30s: a cold server scrape (Apple lookup) routinely takes
        // longer than 12s, and a timed-out fetch used to mean the
        // track's real animated cover never played at all.
        request.timeoutInterval = 30
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true
        else { return nil }
        return try? JSONDecoder().decode(MotionPayload.self, from: data)
    }
}

/// Build 172 deduped + cached /motion-art payload fetch. Every
/// track on an album, the next-track prewarm, and the in-app
/// MotionCache used to issue their own fetch (3 retries each), so
/// animated state depended on which fetch won. One in-flight
/// request per URL; available payloads cached 6h, definitive
/// no-cover 30min, failures never cached.
final class MotionPayloadCache: @unchecked Sendable {
    static let shared = MotionPayloadCache()
    private let lock = NSLock()
    private var cache: [String: (payload: MotionPayload, at: Date)] = [:]
    private var inFlight: [String: Task<MotionPayload?, Never>] = [:]

    func fetch(_ url: URL) async -> MotionPayload? {
        let key = url.absoluteString
        if let hit = lock.withLock({ cache[key] }) {
            let ttl: TimeInterval = hit.payload.available ? 6 * 3600 : 300 // build 173: a cold/false no-cover must not poison 30 min
            if Date().timeIntervalSince(hit.at) < ttl {
                PlaybackDiag.bump("anim-cache-hit")
                return hit.payload
            }
        }
        let task: Task<MotionPayload?, Never> = lock.withLock {
            if let running = inFlight[key] {
                PlaybackDiag.bump("anim-fetch-dedupe")
                return running
            }
            let t = Task<MotionPayload?, Never> { await MotionPayload.fetch(url) }
            inFlight[key] = t
            return t
        }
        let result = await task.value
        lock.withLock {
            inFlight[key] = nil
            if let result { cache[key] = (result, Date()) }
            // Bundle 182: bound the payload cache (was unbounded).
            while cache.count > 120 {
                guard let victim = cache.min(
                    by: { $0.value.at < $1.value.at })?.key else { break }
                cache.removeValue(forKey: victim)
            }
        }
        return result
    }
}

/// Exports Apple's animated-cover HLS into a local mp4 once per release, since
/// the system only accepts a file URL for animated artwork.
final class AnimatedArtworkCache: @unchecked Sendable {
    static let shared = AnimatedArtworkCache()

    private let directory: URL
    private var inFlight: [String: Task<URL?, Never>] = [:]
    private let lock = NSLock()

    private init() {
        // Application Support, not Caches: iOS purges Caches when storage
        // is tight, and a purged video file leaves the lockscreen with a
        // URL to nothing -- it shows one frozen preview frame and never
        // animates. Application Support is not purged.
        directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("motion", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // (1.17ds) Re-downloadable media must not ride in iCloud
        // Backup: exclude the whole directory.
        var backupValues = URLResourceValues()
        backupValues.isExcludedFromBackup = true
        var mutableDirectory = directory
        try? mutableDirectory.setResourceValues(backupValues)
    }

    func video(for key: String, hls: URL) async -> URL? {
        let name = Self.filename(key)
        let destination = directory.appendingPathComponent(name)

        if let running = lock.withLock({ inFlight[key] }) {
            return await running.value
        }
        // A previous failed / partial export used to be cached forever.
        // Validate size AND playability before reusing it; a tiny file
        // is a bad export, and so is an error page / HEVC file that
        // happens to be >= 1024 bytes. Checked outside the lock: the
        // validation awaits, and a lock must never be held across one.
        if FileManager.default.fileExists(atPath: destination.path),
           let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path),
           let size = attrs[.size] as? NSNumber, size.intValue >= 1024,
           await Self.playableVideo(destination) {
            return destination
        }
        // Check-and-insert stays one atomic section, so two callers for
        // the same key still share one export task.
        let task: Task<URL?, Never> = lock.withLock {
            if let running = inFlight[key] { return running }
            try? FileManager.default.removeItem(at: destination)
            let t = Task<URL?, Never> { [destination] in
                await Self.export(hls: hls, to: destination)
            }
            inFlight[key] = t
            return t
        }

        let result = await task.value
        lock.withLock { inFlight[key] = nil }
        return result
    }

    /// Download a server-converted mp4 straight into the cache. No export
    /// step: the file is already what the lock screen wants.
    /// Lockscreen mp4s must survive a slow first-hit conversion + 3G
    /// transfer: URLSession.shared caps an idle request at 60s, and the
    /// Caddy log shows the phone aborting /motion-art.mp4 at 58-61s with
    /// 0 bytes while the server was still converting. A dedicated
    /// session with a 600s idle timeout gives a first-hit convert
    /// (up to ~300s) room to finish.
    private static let downloadSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 600
        config.timeoutIntervalForResource = 3600
        return URLSession(configuration: config)
    }()

    /// Validated cached file for a key, no network (build 172
    /// cold-launch known-album install).
    func cachedFile(for key: String) async -> URL? {
        let destination = directory.appendingPathComponent(Self.filename(key))
        guard FileManager.default.fileExists(atPath: destination.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path),
              let size = attrs[.size] as? NSNumber, size.intValue >= 1024,
              await Self.playableVideo(destination) else { return nil }
        return destination
    }

    func download(for key: String, mp4: URL) async -> URL? {
        // Build 172 dedupe: concurrent same-key downloads (main
        // load + retry + next-track prewarm) each deleted/moved
        // the shared destination, so one caller got nil for a file
        // that was fine -- a direct leg of the animated race.
        // One download per key; every caller shares its result.
        let flightKey = "dl|" + key
        if let running = lock.withLock({ inFlight[flightKey] }) {
            PlaybackDiag.bump("anim-fetch-dedupe")
            return await running.value
        }
        let task: Task<URL?, Never> = lock.withLock {
            if let running = inFlight[flightKey] { return running }
            let t = Task<URL?, Never> { [self] in
                await self.downloadUncached(for: key, mp4: mp4)
            }
            inFlight[flightKey] = t
            return t
        }
        let result = await task.value
        lock.withLock { inFlight[flightKey] = nil }
        return result
    }

    private func downloadUncached(for key: String, mp4: URL) async -> URL? {
        let name = Self.filename(key)
        let destination = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: destination.path),
           let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path),
           let size = attrs[.size] as? NSNumber, size.intValue >= 1024,
           await Self.playableVideo(destination) {
            return destination
        }
        // A cached file that fails validation is dropped, not kept: the
        // old size-only check reused an error page / truncated / HEVC
        // file forever, and the system then silently showed the still.
        try? FileManager.default.removeItem(at: destination)
        do {
            let (tmpURL, response) = try await Self.downloadSession.download(from: mp4)
            // The response used to be ignored: a 401/502 body was moved
            // into place as the "video" when it happened to be >= 1024
            // bytes. Only a 200 is a video.
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: tmpURL, to: destination)
            if let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path),
               let size = attrs[.size] as? NSNumber, size.intValue >= 1024,
               await Self.playableVideo(destination) {
                return destination
            }
            try? FileManager.default.removeItem(at: destination)
        } catch {
            // Falls back to the HLS export in the caller.
        }
        return nil
    }

    /// True when the file is a playable H.264 mp4 the lock screen can
    /// show: a video track, a positive duration, and an H.264 format
    /// description. Anything else -- an error page, a truncated
    /// download, an HEVC stream-copy the server cached as a last resort
    /// when its re-encode failed under load -- is not a video the lock
    /// screen can play, and must be re-downloaded, never reused.
    static func playableVideo(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.load(.tracks) else { return false }
        guard let duration = try? await asset.load(.duration), duration.seconds > 0 else { return false }
        for track in tracks where track.mediaType == .video {
            guard let descriptions = try? await track.load(.formatDescriptions) else { continue }
            for desc in descriptions where CMFormatDescriptionGetMediaSubType(desc) == kCMVideoCodecType_H264 {
                return true
            }
        }
        return false
    }

    /// Why playableVideo() rejected an exported mp4, in plain
    /// words (1.17dr). The export used to fail silently: nil came
    /// back, the app showed the static cover, and nothing said which
    /// check failed -- the file was missing, empty, or not an H.264
    private static func unplayableReason(_ url: URL) -> String {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return "file missing" }
        guard (try? url.checkResourceIsReachable()) == true else { return "file unreachable" }
        let ext = url.pathExtension.lowercased()
        guard ext == "mp4" || ext == "m4v" || ext == "mov" else { return "not a video file (.\(ext))" }
        guard let size = try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber, size.intValue > 0 else {
            return "empty file (0 bytes)"
        }
        return "failed playableVideo() (no H.264 video track or bad moov)"
    }

    private static func export(hls: URL, to destination: URL) async -> URL? {
        let asset = AVURLAsset(url: hls)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            return nil
        }
        try? FileManager.default.removeItem(at: destination)
        export.outputURL = destination
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = false
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously { continuation.resume() }
        }
        guard export.status == .completed else {
            if let error = export.error {
                print("[AnimatedArtworkCache] export failed: \(error)")
            }
            try? FileManager.default.removeItem(at: destination)
            return nil
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path),
           let size = attrs[.size] as? NSNumber, size.intValue < 1024 {
            try? FileManager.default.removeItem(at: destination)
            return nil
        }
        // An export that is not a playable H.264 mp4 must not be cached:
        // handing it to the lock screen shows the still, forever.
        // (1.17dr) Log why it was rejected -- before this the failure
        // was silent, so a bad export looked identical to "no motion".
        guard await playableVideo(destination) else {
            let reason = Self.unplayableReason(destination)
            print("[AnimatedArtworkCache] export rejected (\(reason)) -- deleted, will re-export next time.")
            try? FileManager.default.removeItem(at: destination)
            return nil
        }
        return destination
    }

    private static func filename(_ key: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        // v2: files cached by earlier builds are abandoned, not reused.
        // The cache used to trust any file >= 1024 bytes, so one bad
        // download (an error page, a truncated file, an HEVC stream-copy
        // the server cached as a last resort) was served to the lock
        // screen forever. Fresh files are validated below.
        return "v2-" + String(hash, radix: 16) + ".mp4"
    }
}
