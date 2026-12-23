import SwiftUI
import AVFoundation
import Observation

/// DJ mode (Excel approved option C, 2026-12-20): dot-morph ring +
/// light bars on black, THEMIS logo MARK top-left only (no text),
/// DJ pill top-right. It talks, tells what is coming, and just
/// starts playing -- no stats, no Start button. The small DJ
/// Switch pill switches what is playing. Lines are dynamic:
/// built from the real queue (artists, count, time of day) and
/// rotate, never one hardcoded script.
/// Build 163 (Excel clarification): the DJ Switch behaviour,
/// shared by the DJ screen's DJ Switch pill AND the fullscreen
/// player's DJ pill (which appears after a DJ session). Tapping
/// the player pill switches the DJ song and Brian talks again,
/// staying in the player -- it does NOT reopen the DJ screen.
/// Body copied exactly from DJView.switchSong (build162): pivot
/// to the next vibe, Brian pivot line ducked over the music
/// (never gates the switch), mood queue plays, fetch failure
/// falls back to next() in the current queue. Session-wide
/// count/switching so player taps and DJ-screen taps rotate
/// vibes together and can never double-fire.
/// Mini-set commentary coordinator (Claude DJ spec): the DJ
/// talks before EVERY mini-set, not just the opening / Switch.
/// A mini-set is the server's set when its metadata says how
/// big it is, else 5 tracks of the DJ queue. It lives outside
/// DJView because a Switch from the player pill starts a DJ
/// queue with no DJ screen open, and its sets still talk.
/// Polls Player (1s) instead of touching the playback engine:
/// crossing a set boundary speaks that set's commentary
/// (server line first, generated line on an old server),
/// ducked, subject to the talk-less setting. It stops itself
/// when the queue is no longer the DJ queue it was handed
/// (pre-DJ restore, an explicit play elsewhere).
@MainActor
@Observable
final class DJSetCoordinator {
    static let shared = DJSetCoordinator()

    /// `set N: familiar a / forgotten b / new c, blocked-24h d`
    /// when the server provides counts/diagnostic; nil otherwise
    /// (logged every set, shown on the DJ screen only when real).
    private(set) var diagnosticLine: String?
    /// Session set counter: opening set is 1, each boundary and
    /// each Switch queue is the next set. Talk-less parity and
    /// constructed diagnostics count from here.
    private(set) var setNumber = 0

    private var metas: [DJSetMeta] = []
    private var queueSet = 0
    private var setSize = 5
    private var boundaryIndex = 5
    private var queueTrackIds: [String] = []
    private var startIndex = 0
    private var generation = 0
    private var pollTask: Task<Void, Never>?
    private var pendingFreshToken = 0

    var nextSetNumber: Int { setNumber + 1 }

    // Fresh entry: DJ tapped mid-song, the set waits for the
    // current song to finish. A token so closing DJ or hitting
    // Switch cancels the wait instead of installing late.
    func beginPendingFresh() -> Int {
        pendingFreshToken += 1
        return pendingFreshToken
    }

    func cancelPendingFresh() { pendingFreshToken += 1 }

    func isPendingFresh(_ token: Int) -> Bool {
        token == pendingFreshToken
    }

    /// A DJ queue just started playing (fresh entry install or
    /// Switch mood queue). The first set's line is the caller's
    /// (opening / pivot, already spoken or about to be); this
    /// arms the boundary watcher for every set after it and
    /// prefetches the next set's Brian line.
    func beginQueue(metas: [DJSetMeta]) {
        generation += 1
        let gen = generation
        self.metas = metas
        queueSet = 1
        setNumber += 1
        setSize = size(forQueueSet: 1)
        // Snapshot the queue Player actually installed (play()
        // filters blocked/unplayable rows, so the handed-over
        // list can differ from the playing queue).
        startIndex = Player.shared.index
        boundaryIndex = startIndex + setSize
        queueTrackIds = Player.shared.queue.map(\.id)
        updateDiagnostic()
        print("[THEMIS-DJ] set \(setNumber) started, size \(setSize), "
            + "diagnostic: \(diagnosticLine ?? "none from server")")
        prefetchNextCommentary()
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, gen == self.generation,
                      !Task.isCancelled else { return }
                self.tick()
            }
        }
    }

    func stop() {
        generation += 1
        pollTask?.cancel(); pollTask = nil
        diagnosticLine = nil
        queueTrackIds = []
    }

    /// Excel 2026-12-23: tapping another track outside DJ ends
    /// the DJ session. Called from Player.play for every
    /// non-DJ explicit play. Clears the player DJ pill +
    /// miniplayer wave (djUsedThisSession), stops set
    /// commentary + any talking line, cancels a pending fresh
    /// entry (it must not install behind the user's pick),
    /// drops the pre-DJ queue snapshot (never restore over the
    /// pick) and resets talk/set state so the next DJ entry
    /// starts at set 1. A tap on the DJ queue itself (same
    /// track list the coordinator was handed, e.g. Up Next)
    /// is inside DJ and does not end it.
    func endSessionForExplicitPlay(tracks: [Track], startAt: Int) {
        if !queueTrackIds.isEmpty,
           tracks.map(\.id) == queueTrackIds {
            return
        }
        let wasActive = Navigation.shared.djUsedThisSession
            || !queueTrackIds.isEmpty || pollTask != nil
        cancelPendingFresh()
        stop()
        metas = []
        queueSet = 0
        setNumber = 0
        boundaryIndex = 0
        startIndex = 0
        Navigation.shared.djUsedThisSession = false
        if wasActive {
            DJVoice.shared.stop()
            Player.shared.unduckAfterDJVoice()
        }
        Player.shared.clearDJQueueSnapshot()
        if wasActive {
            print("[THEMIS-DJ] session ended by explicit play "
                + "outside DJ")
        }
    }

    /// Generation snapshot for async DJ work (Switch fetch):
    /// an explicit play during the fetch bumps it via stop(),
    /// and the late DJ queue must not override the user's pick.
    var sessionGeneration: Int { generation }

    private func tick() {
        let player = Player.shared
        // Queue replaced under us (pre-DJ restore on DJ close,
        // explicit play elsewhere): the DJ sets are over. Only
        // the handed-over prefix is checked; refill appends past
        // it are the DJ queue continuing.
        if player.index >= startIndex,
           player.index < queueTrackIds.count,
           player.queue.indices.contains(player.index),
           player.queue[player.index].id != queueTrackIds[player.index] {
            stop()
            return
        }
        guard player.index >= boundaryIndex else { return }
        queueSet += 1
        setNumber += 1
        setSize = size(forQueueSet: queueSet)
        boundaryIndex += setSize
        updateDiagnostic()
        print("[THEMIS-DJ] set \(setNumber) started, "
            + "diagnostic: \(diagnosticLine ?? "none from server")")
        let line = commentaryLine(forQueueSet: queueSet)
        prefetchNextCommentary()
        // Server commentary arrives talk-filtered (/dj/feed
        // talk=less sends sets 1,3,5 only); generated lines use
        // the local parity gate. Off silences both.
        let serverLine = meta(forQueueSet: queueSet)?.commentary
        guard DJTalkMode.current != .off,
              (serverLine?.isEmpty == false)
                || DJTalkMode.current.allows(set: setNumber)
        else { return }
        Navigation.shared.djUsedThisSession = true
        DJVoice.shared.onDuck = { Player.shared.duckForDJVoice() }
        DJVoice.shared.onUnduck = { Player.shared.unduckAfterDJVoice() }
        Task { await DJVoice.shared.speak(line, grace: 1.5) }
    }

    /// Server mini-sets alternate 4/3: size per set from its
    /// metadata (items count), else 5.
    private func size(forQueueSet set: Int) -> Int {
        let m = meta(forQueueSet: set)
        let serverSize = m?.trackCount ?? m?.trackIds?.count
        return min(10, max(2, serverSize ?? 5))
    }

    private func meta(forQueueSet set: Int) -> DJSetMeta? {
        if let m = metas.first(where: { $0.setNumber == set }) { return m }
        return metas.indices.contains(set - 1) ? metas[set - 1] : nil
    }

    private func updateDiagnostic() {
        diagnosticLine = meta(forQueueSet: queueSet)?
            .diagnosticLine(set: setNumber)
    }

    /// Server commentary for the set, else a generated line
    /// from the set's real artists (old server, no metadata).
    func commentaryLine(forQueueSet set: Int) -> String {
        if let line = meta(forQueueSet: set)?.commentary, !line.isEmpty {
            return line
        }
        let player = Player.shared
        var start = startIndex
        if set > 1 {
            for earlier in 1..<set { start += size(forQueueSet: earlier) }
        }
        var artists: [String] = []
        var seen: Set<String> = []
        if player.queue.indices.contains(start) {
            for t in player.queue[start...]
            where seen.insert(t.displayArtist.lowercased()).inserted {
                artists.append(t.displayArtist)
                if artists.count == 2 { break }
            }
        }
        return DJLines.setCommentary(
            artists: artists, set: setNumber,
            seed: DJVoice.shared.sessionSeed)
    }

    private func prefetchNextCommentary() {
        guard DJTalkMode.current != .off else { return }
        // Only server lines are known before the boundary queue
        // exists; generated lines prefetch at the boundary via
        // speak's join/fallback instead.
        if let line = meta(forQueueSet: queueSet + 1)?.commentary,
           !line.isEmpty {
            DJVoice.shared.prefetch(line)
        }
    }
}

@MainActor
enum DJSwitch {
    private static var switching = false
    private static var count = 0

    /// Returns false if a switch is already in flight (dead tap
    /// guard, same as build162 switchSong). onPivot: DJ screen
    /// label update. fallback: DJ screen start() when there is
    /// no current track and no mood queue; the player pill
    /// passes none (pill only exists after a DJ session, so a
    /// track is playing).
    @discardableResult
    static func perform(
        onPivot: @escaping @MainActor (String) -> Void = { _ in },
        fallback: @escaping @MainActor () async -> Void = {}
    ) -> Bool {
        guard !switching else { return false }
        count += 1
        let switchCount = count
        let lineSeed = DJVoice.shared.sessionSeed
        let player = Player.shared
        let vibes: [(key: String, label: String)] = [
            ("night-drive", "Night Drive"), ("locked-in", "Locked In"),
            ("slow-morning", "Slow Morning"), ("afrobeats-heat", "Afrobeats Heat"),
            ("gym-mode", "Gym Mode"), ("heartbreak", "Heartbreak"),
        ]
        let vibe = vibes[(lineSeed + switchCount - 1) % vibes.count]
        switching = true
        let gen = DJSetCoordinator.shared.sessionGeneration
        // Build 156: music keeps playing; the pivot line (pregen,
        // cached) joins ducked and never gates the switch.
        Task {
            defer { switching = false }
            DJSetCoordinator.shared.cancelPendingFresh()
            let moodTask = Task { () -> (tracks: [Track], metas: [DJSetMeta]) in
                do {
                    let payload = try await API.shared.mood(key: vibe.key)
                    return (payload.items.filter { $0.isPlayable },
                            payload.djSets)
                } catch { return ([], []) }
            }
            // Pivot line is this set's commentary. Talk-less
            // applies by set parity (Less = every 2nd set); the
            // switch itself always happens either way.
            if DJTalkMode.current.allows(
                set: DJSetCoordinator.shared.nextSetNumber) {
                Navigation.shared.djUsedThisSession = true
                Task { await DJVoice.shared.speak(
                    DJLines.pivot(label: vibe.label, seed: lineSeed + switchCount),
                    grace: 0) }
            }
            // Voice done: give the queue a short grace, then play
            // whatever we have -- never hold the music hostage.
            let fetched = await withTaskGroup(
                of: (tracks: [Track], metas: [DJSetMeta])?.self
            ) { group in
                group.addTask { await moodTask.value }
                group.addTask {
                    try? await Task.sleep(for: .seconds(6))
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first ?? ([], [])
            }
            let tracks = fetched.tracks
            // Explicit play elsewhere during the fetch ended the
            // session: the user's pick wins, no late DJ install.
            guard gen == DJSetCoordinator.shared.sessionGeneration
            else { return }
            if !tracks.isEmpty {
                onPivot(vibe.label)
                player.markDJReplacedQueue()
                player.play(tracks, startAt: 0, fromDJ: true)
                player.ensureAudibleAfterDJ()
                DJSetCoordinator.shared.beginQueue(metas: fetched.metas)
            } else if player.current != nil {
                player.next()
                player.ensureAudibleAfterDJ()
            } else {
                await fallback()
            }
        }
        return true
    }
}

struct DJView: View {
    /// Build 157: when DJ is opened from the player, close
    /// dismisses that cover and returns to the player. Nil
    /// (Home entry) keeps the existing nav.showDJ behaviour.
    var onClose: (() -> Void)?

    init(onClose: (() -> Void)? = nil) {
        self.onClose = onClose
    }

    @State private var nav = Navigation.shared
    @State private var player = Player.shared
    @State private var session = Session.shared
    @State private var phase = 0          // 0 hi, 1 coming up, 2 playing
    @State private var switchCount = 0
    @State private var loading = false
    @State private var failed = false
    @State private var lineSeed = DJVoice.shared.sessionSeed  // stable: Home prefetch line == tap line
    @State private var openingPlayer: AVAudioPlayer?
    @State private var pivotLabel: String?
    @State private var djSets = DJSetCoordinator.shared
    /// Fresh entry: current song still finishing, DJ set queued
    /// behind it (not started, queue not inherited).
    @State private var pendingFresh = false
    @AppStorage(DJTalkMode.defaultsKey) private var djTalk = "normal"

    private var upcoming: [Track] {
        guard player.index + 1 < player.queue.count else { return [] }
        return Array(player.queue[(player.index + 1)...])
    }

    /// Next distinct artists after the playing one -- Coming up
    /// must never repeat the artist already playing.
    private var comingArtists: [String] {
        var seen: Set<String> = []
        if let cur = player.current { seen.insert(cur.displayArtist.lowercased()) }
        var out: [String] = []
        for t in upcoming {
            let a = t.displayArtist
            if seen.insert(a.lowercased()).inserted { out.append(a) }
            if out.count == 2 { break }
        }
        return out
    }

    private var headline: String {
        switch phase {
        case 0: return "Hi, I'm your DJ."
        case 1: return "Coming up:"
        default:
            let lines = ["Playing now.", "Locked in.", "Keeping it rolling.", "This one's yours."]
            return lines[(lineSeed + switchCount) % lines.count]
        }
    }

    private var subline: String {
        if pendingFresh {
            return "This one finishes, then your DJ set starts."
        }
        let count = upcoming.count
        switch phase {
        case 0:
            let hour = Calendar.current.component(.hour, from: Date())
            let greet = hour < 5 ? "Late night session." : hour < 12 ? "Morning session."
                : hour < 18 ? "Afternoon session." : "Evening session."
            return count > 0
                ? "\(greet) We got \(count) songs coming up."
                : "\(greet) Lining up your queue."
        case 1:
            if comingArtists.count >= 2 {
                return "\(comingArtists[0]), then \(comingArtists[1]). Same scene, keeping it locked."
            }
            if let first = comingArtists.first {
                return "\(first) next. Same scene, keeping it locked."
            }
            return "More from this scene, queued behind this one."
        default:
            if let pivotLabel {
                return "Switched to \(pivotLabel). Don't like it? Hit Switch again."
            }
            if switchCount > 0 {
                return "Switched. Don't like it? Hit Switch again."
            }
            return "Don't like it? Hit Switch."
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    // Logo mark only, top-left. No THEMIS text.
                    Image("LaunchLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 44, height: 28)
                        .accessibilityLabel("THEMIS")
                    Spacer()
                    // Build 163: closing DJ is what earns the
                    // fullscreen-player DJ pill for this session
                    // (home card -> DJ talks -> close -> pill
                    // stays). Set before dismissing so the player
                    // underneath already shows it on return.
                    Button { nav.djUsedThisSession = true; player.restoreQueueAfterDJ(); if let onClose { onClose() } else { nav.showDJ = false } } label: {
                        Text("DJ")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 9)
                            .overlay(Capsule().stroke(.white.opacity(0.8), lineWidth: 1))
                    }
                    .buttonStyle(PlainHit())
                    .accessibilityIdentifier("dj-close")
                    .accessibilityLabel("Close DJ")
                }
                .padding(.horizontal, 24)
                .padding(.top, 18)

                DJDotRing(playing: player.isPlaying)
                    .frame(maxWidth: .infinity)
                    .frame(height: 340)
                    .padding(.top, 26)

                VStack(alignment: .leading, spacing: 8) {
                    Text(headline)
                        .font(.system(size: 34, weight: .bold))
                        .tracking(-0.8)
                        .foregroundStyle(.white)
                        .accessibilityIdentifier("dj-headline")
                    Text(subline)
                        .font(.system(size: 16))
                        .foregroundStyle(Color.white.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("dj-subline")
                }
                .padding(.horizontal, 24)
                .animation(.easeInOut(duration: 0.35), value: phase)
                .animation(.easeInOut(duration: 0.35), value: switchCount)
                if let diagnostic = djSets.diagnosticLine {
                    Text(diagnostic)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.45))
                        .padding(.horizontal, 24)
                        .padding(.top, 8)
                        .accessibilityIdentifier("dj-diagnostic")
                }

                if let cur = player.current {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Now playing")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.white.opacity(0.55))
                        Text(cur.displayTitle)
                            .font(.system(size: 24, weight: .bold))
                            .tracking(-0.5)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(cur.displayArtist)
                            .font(.system(size: 15))
                            .foregroundStyle(Color.white.opacity(0.72))
                            .lineLimit(1)
                        if let next = upcoming.first {
                            Text("Next: \(next.displayArtist) — same scene")
                                .font(.system(size: 14))
                                .foregroundStyle(Color.white.opacity(0.72))
                                .lineLimit(1)
                                .padding(.top, 10)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.25))
                                Capsule().fill(Color.white)
                                    .frame(width: geo.size.width * player.progress)
                            }
                        }
                        .frame(height: 2)
                        .padding(.top, 8)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 30)
                } else if loading {
                    HStack(spacing: 10) {
                        WavyLoader()
                        Text("Lining up your songs…")
                            .font(.system(size: 15))
                            .foregroundStyle(Color.white.opacity(0.72))
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 30)
                } else if failed {
                    Text("Could not line up songs. Hit Switch to try again.")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.white.opacity(0.72))
                        .padding(.horizontal, 24)
                        .padding(.top, 30)
                }

                Spacer(minLength: 12)

                HStack(alignment: .center, spacing: 10) {
                    // Talk-less setting, grey pills like the
                    // Settings toggles (selected = mid-grey,
                    // never white). Same persisted key as
                    // Settings -> Playback -> DJ talk.
                    VStack(alignment: .leading, spacing: 6) {
                        Text("DJ talk")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.white.opacity(0.55))
                        HStack(spacing: 6) {
                            ForEach(DJTalkMode.allCases, id: \.rawValue) { mode in
                                Button { djTalk = mode.rawValue } label: {
                                    Text(mode.label)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 13)
                                        .frame(height: 34)
                                        .background(
                                            djTalk == mode.rawValue
                                                ? Theme.toggleOn
                                                : Color.white.opacity(0.12),
                                            in: Capsule())
                                }
                                .buttonStyle(PlainHit())
                                .accessibilityIdentifier("dj-talk-\(mode.rawValue)")
                            }
                        }
                    }
                    Spacer()
                    Button { switchSong() } label: {
                        Text("DJ Switch")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 26)
                            .padding(.vertical, 15)
                            .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(PlainHit())
                    .accessibilityIdentifier("dj-switch")
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 34)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dj-screen")
        .task {
            DJVoice.shared.onDuck = { Player.shared.duckForDJVoice() }
            DJVoice.shared.onUnduck = { Player.shared.unduckAfterDJVoice() }
            await start()
        }
        // Same overlay class as the player: a field focused
        // underneath keeps its keyboard over DJ. Drop it on open.
        .onAppear { hideKeyboard() }
        .onDisappear {
            // Closing DJ cancels a pending fresh entry and ends
            // set commentary with the queue restore. A Switch
            // from the player pill re-arms the coordinator.
            DJSetCoordinator.shared.cancelPendingFresh()
            DJSetCoordinator.shared.stop()
            DJVoice.shared.stop()
            player.restoreQueueAfterDJ()
        }
    }

    /// Fresh entry (Claude DJ spec): DJ tapped mid-song lets the
    /// current song finish, then the DJ set starts. The current
    /// song is never restarted and its queue is never inherited;
    /// the pre-DJ snapshot still restores on close. Paused or
    /// nothing playing: the set starts at once. Commentary for
    /// set 1 is the server's per-set line when provided, else
    /// the generated opening; later sets talk at their boundary
    /// via DJSetCoordinator. Music never waits for voice: the
    /// set plays first, Brian joins ducked (on-device fallback
    /// if his line fails), subject to the talk-less setting.
    private func start() async {
        player.snapshotQueueForDJ()
        playOpeningSound()
        phase = 0
        let phaseTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            if !Task.isCancelled { phase = 1 }
            try? await Task.sleep(for: .seconds(3.5))
            if !Task.isCancelled { phase = 2 }
        }
        _ = phaseTask
        let entryTrack = player.current
        let deferFresh = entryTrack != nil && player.isPlaying
        pendingFresh = deferFresh
        if !deferFresh { loading = true }
        var tracks: [Track] = []
        var metas: [DJSetMeta] = []
        do {
            // DJ pools first: /dj/feed mini-sets with commentary.
            let payload = try await API.shared.djFeed(
                talk: DJTalkMode.current.rawValue)
            tracks = payload.items.filter { $0.isPlayable }
            metas = payload.djSets
            if tracks.isEmpty { throw APIError.transport("dj feed empty") }
        } catch {
            // Old server / endpoint down / empty pools: home feed
            // queue + generated commentary, never a dead DJ tap.
            if let payload = try? await API.shared.feedPayload(
                userId: session.userId, section: "home", k: 30) {
                tracks = payload.items.filter { $0.isPlayable }
                metas = payload.djSets
            }
        }
        loading = false
        guard !Task.isCancelled else { pendingFresh = false; return }
        if tracks.isEmpty {
            // Feed failed/empty: never a dead DJ tap. Keep the
            // current song (or cold-start it device-first) and
            // talk over it, the pre-spec warm behaviour.
            pendingFresh = false
            failed = entryTrack == nil
            if player.isPlaying || player.startDJPlayback() {
                failed = false
                var artists: [String] = []
                if let cur = player.current { artists.append(cur.displayArtist) }
                if let next = comingArtists.first { artists.append(next) }
                speakOpeningIfAllowed(DJLines.opening(
                    artists: artists, count: upcoming.count + 1,
                    seed: lineSeed))
            } else {
                speakOpeningIfAllowed(
                    "Hi, I'm your DJ. I could not line up songs. Hit Switch to try again.")
            }
            return
        }
        var seen: Set<String> = []
        var artists: [String] = []
        for t in tracks where seen.insert(t.displayArtist.lowercased()).inserted {
            artists.append(t.displayArtist)
            if artists.count == 2 { break }
        }
        let firstLine = metas.first?.commentary ?? DJLines.opening(
            artists: artists, count: tracks.count, seed: lineSeed)
        if deferFresh, let entryTrack {
            // Warm Brian's set-1 line while the song finishes.
            if DJTalkMode.current.allows(
                set: DJSetCoordinator.shared.nextSetNumber) {
                DJVoice.shared.prefetch(firstLine)
            }
            let token = DJSetCoordinator.shared.beginPendingFresh()
            var lastPosition = player.position
            while DJSetCoordinator.shared.isPendingFresh(token),
                  !Task.isCancelled {
                let wrapped = player.position < lastPosition - 5
                    && lastPosition > max(0, player.displayDuration - 12)
                lastPosition = player.position
                let ended = !player.isPlaying
                    && player.displayDuration > 0
                    && player.position >= player.displayDuration - 1
                if player.current?.id != entryTrack.id || wrapped || ended {
                    break
                }
                try? await Task.sleep(for: .seconds(0.5))
            }
            guard DJSetCoordinator.shared.isPendingFresh(token),
                  !Task.isCancelled else { pendingFresh = false; return }
            pendingFresh = false
        }
        // Music first, voice over it. This replace is what arms
        // the pre-DJ queue restore on close.
        player.markDJReplacedQueue()
        player.play(tracks, startAt: 0, fromDJ: true)
        player.ensureAudibleAfterDJ()
        DJSetCoordinator.shared.beginQueue(metas: metas)
        phase = 2
        failed = false
        speakOpeningIfAllowed(firstLine)
    }

    private func speakOpeningIfAllowed(_ line: String) {
        guard DJTalkMode.current != .off else { return }
        Navigation.shared.djUsedThisSession = true
        DJVoice.shared.speakOpening(dynamic: line)
    }

    /// DJ Switch: pivot to a different vibe, labelled. The DJ
    /// speaks a short pivot line (same voice route) while the mood
    /// queue loads, then the new queue plays. If that fetch fails
    /// it just skips within the current queue -- never a dead tap,
    /// and the voice watchdog means play is never blocked.
    private func switchSong() {
        let started = DJSwitch.perform(
            onPivot: { pivotLabel = $0 },
            fallback: { await start() })
        guard started else { return }
        switchCount += 1
        phase = 2
        failed = false
    }

    /// Excel-picked opening sound v3 option-5 sub heartbeat, embedded (0.85s mp3) so it
    /// always plays instantly with no network or bundle lookup.
    private func playOpeningSound() {
        // Cold app: the session may never have activated (or
        // another app owned audio at launch). Same .playback
        // config as music/voice, activated before the heartbeat
        // so heartbeat + Brian voice + music are audible cold.
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        guard let data = Data(base64Encoded: Self.openingSoundBase64),
              let p = try? AVAudioPlayer(data: data) else { return }
        openingPlayer = p
        p.prepareToPlay()
        p.play()
    }

    private static let openingSoundBase64: String = "SUQzBAAAAAAAI1RTU0UAAAAPAAADTGF2ZjYzLjE2LjEwMAAAAAAAAAAAAAAA//u0ZAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
        "AAAAAAAASW5mbwAAAA8AAAAlAABVgAANDRQUFBoaGiEhKCgoLy8vNTU8PDxDQ0NKSkpQUFdXV15eXmVla2trcnJyeXmAgICGhoaN" +
        "jY2UlJqamqGhoaior6+vtbW1vLzDw8PKysrQ0NDX197e3uXl5evr8vLy+fn5//8AAAAATGF2YzYzLjI0AAAAAAAAAAAAAAAAJATg" +
        "AAAAAAAAVYA4iQu6AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAA//u0ZAAP8AAAaQAAAAgAAA0gAAABAAABpBQAACAAADSCgAAETEFNRTMuMTAwVVVVVVVVVVVV" +
        "VVVVVVVVVVVVVVVMQU1FMy4xMDBVVVVVVVVVVVVVVVUXBQKBMNh0KAIAAAAAC/YMHHC1jFGhE4/51IdMYwDv88wwGMMA9AKTCJAV" +
        "EwDcBy/zAHwBUOADzAawFQwE0BSwbYA3YABMDg3h7gfGHzgbIhYkDZrjvIAMwBxoAsMDEP5odL7uDYCH7Bc8FvwpH9C245oypNDn" +
        "ECLv/Q05dLqSRkij/0NN6BioGhKEvwfAk+DQlcKf5wvDBc/V///3F9ImEgcDYbCZYQIAAF+wYKqEVGH0BpR/+qTGYx4Hc55gIK8M" +
        "B7AWTCFgVcwDUBy/zAMQCUHAE5gNYCoYCaApYGIQAwAAJgcG8PcD4w+cDZELEgbNciZMEUAFAH6hc780Ol90gtBFJCCwfEOT+1tx" +
        "mRcpNDnDnEz/23l0umReLyy75SfKBIGhKEvwfKOPg0LnVL/nC58IF9X///OJYA9TLBkNfgfJDQrCqQeBwTBlgRUwCIAHMCEAGzAX" +
        "QC4ZAHBoAdMAIAB32z5q5ocYHqJCValPPCoxbw0CiKr1MXiUi7aKNhfFmWmrmuF1GkMIVVKVZWbrk8c+iPthl/8VHoYZbVeH7BZg" +
        "D1EsAQ1758qNEwLBDBIgCcwXAErMA0AFTAegAcwF0AwBIA8JACJgAwAK8VusIgOWSPa61BFxYaBQBHUV4DK6wYelRRrb//kq//u0" +
        "RPUABPc5Rm5+YACaJgjMz8wADQAjCD3xgAGUg6EHvgAA2NirNVvJ4jCzjDy7WsrJFiz3arnUpuoWLRsy1ap5QAOyn+hDNnTSUzRo" +
        "fpMIyBxTm7cNZIc+8w3BkmPFQCWeXTFnNtJdp4UFAbEoOmERYRtpVXRmOvpV387p3//rb//bFP9n+9OtwDHLjMcw5xpfNc3DvDCP" +
        "ASo7N8Nz1zHQkxIBAVKZWfg4dQcJhtM1YRzHlDQJuw2ZiYTaJAYD9dnGyIhFLUBTsy4OtPoWmC4FiYVK3Ic7UCjaW5tfLZbjhOgt" +
        "pvkAYkifzpVMCpo5aUB0srYhqfWnTOlFqsBPqVC8oejFAyNDddhofzp65trHCjpWAfgpZGG9JJ06UIuoFotxhn62v5oiEvX1VawM" +
        "tVfEiNLRUyFG37SeHayon5ppxURDJWFA+VS+oEbphSsFsR5gsq5ZZ2VXOS8zuCCcG5rwo2RPrt6nzSiIhWItgOhfmQtBGsxxGtlT" +
        "zmj08dTASs4mdXbJgYDczH42OnxIAZAHI2YZH3GmyllIh7+JiGEWCCdt4bhKZ8oBjpECUdSKabPLrf9rzAZBw+ITcBpCuH02Ke5x" +
        "Bv/+/////////7jUUVQE1yoaeMeCC8DBIgPMzNLjDhzBBsS4LbAoLs3VysRvJ5rTfyQkA5tMjWJ1AyFVzyNE8jJjiAuKiRciFJsS" +
        "D5gnefJw4QlmHgKiTwlOLkKFAgYiSj+liEoIzBKPRgjE59uZK9CG0BMWXVPDBKWj//u0ZP+B0kYGw5P80IEFDhdRf28YSCAbFU/7" +
        "QANVON4B/iRoHQ+eIBStODislQ1BKPIWk5srvlHJIQ8RkWMUiNk5GoPGzSg91KkgJmUFiAmFT0hWhyyQKY2oh0VLIJmxQu0jJEQg" +
        "ZacPBg4XJZnCRCLW4NLkCERrdNDQofgaErdil80yejNWeS0AQgaqQQ6mi6GNMYEGjVChvwxwYYMMNmAIzBMQJ0wNsE1MDTAFyEAH" +
        "TjBIBKDgD+L3+i6kLrlVioXXQf0XBkUQaQqIbc5XT96v7b/97qar6r+wZ//7PWQBmAS7CaC2SkmMtBqhhJgLoIgCcwA4AMMBuAFG" +
        "XQAulpDoyqW09BKZsVmRMMonwLoysWiWXUPxsYUQz2SMnECBZ5IGgy0ytUEBEnmq0gXewcNCVI0jYFUVHk5DKWlUdsUIdfKBAqd0" +
        "hUSYwwlJYPVlzgRoCdI409S0zWtiYlJFbtCQqm2zfUnhtpBw+un3SRUkw6IrXJV10eqEKiOaNsuPsmH7AhnPwrOshKfjphIzqiGS" +
        "GGoXc4dEL9YLzlnsULdXGFIGC4ZRpjUIYUfoa0vGWNgmhp25LMYdQEqmDeAUtIYSQAyVTBUwHCiBMINO0dyns212tf34XkkPrVS2" +
        "uX9a69atBv0ehP/cmO47Rqf//Z//6RoACgKCEAIJithRUYrQDHmittu5hOYLEa3i2DGAlhRJgdYAMNAABgZQAMHACZgS4Esqo4k3" +
        "AEPLnbOTRyObD5U9SHR6ORVUCtlKOuON//u0ZNuAArMHw818AADEDiehr6QAChAZEhnwAAQDwt7bPsAAKkNAYPaLz6I6fdfdPHj0" +
        "vlccXyoTKFZl3V75eXQxPJCozE9CXxyXnSkn+dptKR4uUkhcWVyGNZ5pwdFs7QYm8UqrnXyofMtgMPLp5CdXS3J5jQ3U1ZXqrstX" +
        "Cuqk1HjGjxcfltargblQc7ZJWEnM0dWsKnFUZZEo1WrjAgzEwqPiW6jQl1FTqI/hND1XMzMzMzMzMzMzMz9m3i4VlbtqdszMzMzM" +
        "zMzMzMzKs65a6dMLjNPxTgAAgAADZHitgwmQJrPkYHCDD1AnQ6N9kvMEpC2jBBwIqyYFGBrywwT4ChvuknuR64v/u9P//q/0Uf//" +
        "///1//u//+yoACEWEA4v4yrMCmA3zRXh3Qws0FkM9GGUzBhgnwwQMAiJgBkwE4AXbMYCgBPspgKo0K1AdZ5MYSZPEsCdkbJEiaST" +
        "ZYxBQne+20RqrUE6pxzlVn08tYZKNyRE8mMciRMKRNTKULIyEmDzdauH5qwLdEIUbM1l0fl2DZs/KbI8mXOjIeIiSB5eeolZkJqJ" +
        "Am3ii844FCRqyCJebnWz24B98yBlWcEljSyAy9VAec05GsbD91MsK3m5ayuxIiSbfTe//////////9SbAphyKFxFcv/////////+" +
        "ohiR01Jscx1H2QrRBh2oa+Zb2TOGKcBbZ8aiSIYw8IRmC4AoUQMGtAiJSYRWBdVLxIeLCYMySmEEzBpit1skXDqw0WGDBYimTuN0" +
        "//u0ZLOAAh4GRS58AADgsLfVz6QADjgbDBnwAAMAQt/XPmAAIdJMY4fUhxhiigTY1Js7SJAyG1k0ECx+mdueywukSEFEXptV/6DC" +
        "ILtf/8PjZggAIAAAAdWmb8mGggWRlLaZQYBkD+mpqCcphuwI+YHsAYQAYCaA9IDQUEDPTFJXelkHyltSKRnEpwHO9H6Sg4mqYk+S" +
        "zjjwya0ZSNp04Y885OC6eHy0KsjO49mGsVTmIO1K97TftpzYxGTf2AgstCjDsw1OzEST9mPWqNDTgoqSKam05orSznloES6BrbTT" +
        "D1F8tSld09nV4fcQLN9YeajCVf/////////8DJHluZGGkoT//////////7qN/fSc4idVAUAAAgEEgO20aPTGawvo9jsv2MavDLja" +
        "RyV4xGYJVMFAA+39MJAAtYwYE6BJWSY5AyxfvZuU209W+32Pe12PRvb+/8SX3+ixGit2yylX+z//7P/y1BzUAV0YMKB4mz+IG5ia" +
        "IZIfdKTomNZgtRgJ4BApcYHkBhpjGDUAADeyCHnepp6URIHM2IzwDzISIrtpRVqzU1IK8hSYPwV7TM36o2ZJ2rMrKVchS3R9dkjW" +
        "XRnV1CQ6xTImSrp4uy0+Gn1po3CuSDm5pyQGdpqS66v11WKihJSxWLiBlciI2m2W01DTXeywW0okvPFIm0EbpGvCyVzcEzjFzaSM" +
        "YyVjJhXYyVUtJvjBBa+7//////////zjSEsijN8yN0f/////////+zZCXQpsnG0iixm3//u0ZJYAAqkGRMZ8AADVELfQz6QADLAj" +
        "DhnwAAOLwt9XPrAARWEYsUEmn5ZKIRk9AIyZNdiZmMRhbhgn4DtLDB+wFXEwZQCnnNcx++LuQ5ZneuWdupfSoWS5BNOtJVCwjHtQ" +
        "TcuxlA42aGL1HSym1ioohNSqNqxyLKzlqEWtqR/9rVvQz/7siAEAAAAYGC4AGI+A7JhrR/2YvsDCndXJhhiCAMaYHiAsR4wTEAkd" +
        "cwM0AmZ7LKWxK178PINUFJ6I7mrEs9BWUDvUMh+Y1BqJ8pHaWJFR9KUkWKKLKmhJLWn3rH1KLCliRgdk3QJhccg2QlxyTdFdROUT" +
        "ZdpuehJN5NcckkEzVJmYHCcX284vLCw1VL2G0GxmhXTXG1Kqkwf6mbPmOcNSYcJhrT0S0sZL6Ipw4coxLTqKSbTypHJZCJUTFSY0" +
        "yWZDYKFmpLkr//////82NzqWiakATTpsz//////9x1U41dNbN0EVPyfZhjKtQWI0KkmiMPKCYTb6C7QwvIKdMI6AVtmChgOlOYJa" +
        "BFWCJB9r29VC0JpKElra9x5ebG1x7lPpprZmN6H53c27Ta9K1NTPlh7bmViriVCxa4Yj/7VTLRf/1tlKjE2HpUw+ENyPkBQ3DFVQ" +
        "Vs3aAKCMCDCWTA8AOkv4YIYBdMvMDFAboZsX4BqWr8F5vuVY6mk1l81XVCL4hxtIkUdz8YzeshRKkbM5ruRuxRfn8fD9Vx+NEiUU" +
        "ntFFIUrR2DPXkqjkU+sWz5pu6U/pV5ZKEmJO//u0ZGqAAwIGQ4Z8AADJkLfgz6QADCAhDhnwAAMwQt+HPoAAikQ0a2oK2iUm5DbK" +
        "l412T1qYotNdJPUa85wW6xrFlF5SWXt80rQYjIlLxrSFNBNU5VHII//////////+QUtG24a/qJf/////////9DqQ6lNkkk0KaP/M" +
        "IIjEhgnQ6rl4nMJ/DVDtLz+gw6EHzMDXA4/MF4Av7BgjgGJK8N1dDmTCFi6F2PCFR3e+2SZe1v1wDV2vXRF70FVtW2fZYliBSnFg" +
        "u7nhVyZzvGLTj2f+RaKxAr/7NKhAADK/jQgwLUCeOpsBnzDhALY4hln3MYPDKDArQClkhgYoCvAJgyQEPjB9+H/msgjFRgWJMdnJ" +
        "EKeBQe7Y8+yxKOG5dhySKnYvSDTSBYqWKKtGHlq558B6LlwHgejw6JQ41ELRxrZSXY8PEMHlh8PsGkDO0FtVynd7kxDBeApM3JRh" +
        "44UZTWLsckCYx1HGqOMcQZGsLlPQuSULDKDuTTkDqHOMmzZNzxOSaQKGWjl8f//////ighB2WaVA4cNsZ//////+KQzPiVSXEBk+" +
        "VaJENhDUmDHQxL0wnMEnMLGCRTA/gCsqAQBga4EYHAHRAADmAWAEqZk1rndaHE7uV7ukjp1aVksx5bh81jab6xFv8Llp7WRUfZI+" +
        "TSeZFDNTn+HkvJlliFNFVmBvlck7zInpHoDbOhSdfUz+d882sSi2cms/KpxSLOqSN0rTEgOkbmAc/KI9qM4/L5zDnhOMwhgOxMPa" +
        "CiTA//u0RE0P9CZpwAd8YAKezafg74wATSAZBA/7YAmkA6CB/2wB1gBIwLcEgMEjAkDABgDUSAMjAMAD8SAMZRf7d1XnrSM3Uggm" +
        "fRLgl0CCHhVhQMUg4NhDoZqXagwp6Ke/+ih2Ch91dBc13WUxgjYmEILhCrGeM1W4NkJQUMwzqgzKHIkVGighbGxijTDh8zhq6F0T" +
        "2UGq3YBKQJI9JGIgnsqGo6vkIocNoYdi2dpDhweNw0Z9IyOSloQxcAHjlxUM3ChrBRwBh8tWsJBro5+2rLjORbr3WpopdIasFQZW" +
        "J3G2CKkryIjy2ryUoNcX5lX7XNvv/f30/h3/PFiOp+2dbWXzp/Yo9y2Es6E3tsrqHW367H7Z9r5zVo/m45SdAyO49KoyKgIBOzDQ" +
        "AHU4CaDGQss+mg9OFz38ClgO2r827z0n3W0pSPfG789l8Xf9UwCkvRw+p2sBN+t+o2i/aOX8mYdFvNvbQZRkKvLVu21baeNg6249" +
        "avfFfU382gLZvdJFM0t/0zEHE6Aw2YXVMEJBXzAuwK4wQACQMBUAUjAHgB8wCcADCoAegOXpID48BrBh6AqsVmRrO7IseLdmVc2A" +
        "jE6FbQsNVZtZa4exbVvcjywoPWyjoUtKi4YfTpf6bOs2M1gIcA8vRd4OGDZWzLiRRkwhkKtMCxBLjA6gL4wIwCMAACeEAEaqY8AR" +
        "AoAMvP9Dsqll+ECg6lBESo01olHCrOkMHzCRAS8TCrsBYzaAeQGuTEI2wRCMjLDJE3rCNBpK//u0ZGAAAw0GwgV8AADODhelr6QA" +
        "TyAjChnwAAKnwuBXPlAAfY1ZtdVC2hZk40RooqnW8wypArJlBJERaiSPTYuSNc2wQvEJiBco9p9xZVKq4z2FIMnatZKPPSzwopDW" +
        "1MNJQZkcgys2q2sX1CfxHU4HkCcjKS7WelEKAmxpTUOiSTSpMgUeQSjJETxonQstKas1McLqU1GHtBV5xZx/UYl8F2n+VCLBi7gP" +
        "4YISBQSMwXcCgqGCNgat3+46vDz8FyiIlSFSIuWeFEtTSQDqzriSz7lUOEphpJSCIqGDNQfFTSxcDm02lKTwuFSLlJJgohs6Bmnm" +
        "VhJGxtqhUi40Lv/9IFawI3/+kBnnOLAACAAAGxuh6BhhoF8aCOMrmEIgN5nLpm8YCeClhwNRLTAPgCi0YCmAmW86sgszm1FR4oOQ" +
        "QD7vMUpw+o8SRRB7C/V0AtGPWjDDIlVjyLUWQjIceo4lgYecOmHmlHoxLOYiDlcRIeVCq61B8VIQc5HMhlFWKdEQrjbKScXXMY5G" +
        "YaLuNkUioIud6xdWMMGneMOmVLksYUb///zss57HEhcv///K7Rh1cQYcRT5z70Q30ZyvNWaLKTE0Ab0wn8KYMEvAWjAWwEMwOAC3" +
        "MBCAJTAFQCIwEEAqXfHat7mslKNn61Ig7lmqEWW5rSKbLs5kjyjR4IyK9VLWhxO6yQjlym8i63hqYLJQZEsJkVVjMSQ/qlpmZWpt" +
        "5HkSul4TTKWo2pZa1N0+Erf9hHwqxnH1k58ougBI//u0ZESJlFBsQAd8YAKerdf275gASWwbCs/7QAIJuJ/V/gwgDACrKABgBL7u" +
        "aFkR1GG6AnhgiQH6YHcBKmALADxgEICYAgH4RAAbDi/rq3M8cZXmQMaDXw8VOHINqO7lwg31hsGkCJAEYrS7KRZKyfPmHSsoGxXI" +
        "pK75GZMPyDPsYnLIUyUtL1Xq5e9ysUbuugrO7vssXH9pfCmbob8z0lHaYjYSlsvv/Ua2ZPO5HPv+12yblkf6+5m/lSym/vrju3Ql" +
        "KRlDK5szU0achXNiQ5gwUAdzb3DTLzLljBAWdRVtoraFC63IfaojFzAmBN0dOtYdseVyv+1e3o6PiqF7HC4skY3uf+rtSj9T7dTN" +
        "SAkM+mayjFhBlM8hGTLoRBTYCDMNEAiEyFC0HZgJAzuFejijfJM34LQYMShyyhy1jLFCpiaD2EUaBdaoZjGdsupdyEKP4QyzfeqR" +
        "2TBNCB7MXleS680OZv1KiMDiJFKbXyHLaGOV/ewlfoJCrk5FdzKQctpkDSr5KVfimGmwizMyZhbqNLouNDJjwRI0klizE3FmPK0z" +
        "b340JNMXJC9qvi/K/pbZzHs8v+MnvzH8yicp9Jq/kZ/eT/r/W5+nDeef2slD0cFoa5fvM6Rfa2vOf38M6YcLSv+0fJVqdylrpMdr" +
        "//7+f/Ct5InCUP6/iMAAa1M+3GNKA2ZiSwiuYLiCYHsXZw7saUfmSjgYCrSQAsmApJtCufU/IdrFv7zVRU92FDjJHuMpKryKa105" +
        "zNc+nvb3//u0RFcP00sHwQP+2AJYhAhCf2UWDLAdBA/3QAmeA+BB/ugB1aG0+9zWGJOizvklJMoJxTb6ylpvSqRua+4XZml+CGfw" +
        "qnpTHGNmvECSFJNebhQ7a3UXL+DGWtqmEBf2d1/q6zbeWB9/c9TXtO+UonUV2/83/007n1jRLjGeEFB2+usX/z7dCCOknzGeyzYP" +
        "z/3X0/yP779nknKbs0ctWb1G9WKqpnvyRmwNJ/7hxGZsThkgaeTSWHQLKsbEDzSgKQftu8JX/pZuoPfUGTqryfLxXjHe9CXDk37Y" +
        "5g+599nSeWoHnbi/2dm9vkn1x6Z+6znO7er3Sr9Ukv62tJ76/XavWPvhAC0yimrVHo5j1JTqY96IBmDzgy5gXYCEYDkAoGAmAIwG" +
        "AJVEWys6WpY/Wv9KJ+ru7PtKRQaRGVYQIEIq0IMtYYcGT65sVa5z3VBBLo88ipTixXau43SpAyc2OXJgB+tD6ULUrcr9aqnANSuY" +
        "+TTQTm8yhsRfMIlCKzBPwCwwKIBOMBYAciYCBVe3VF5JCwtgs+IwO97CIZByljAGKlyExDe7Ru10aorY+ykAxzi0YnejW6zWLN9T" +
        "aW82ve2pZdltu4OMPhHL7jILQYQ1hFAoMNmCtTjSBXgw5wIJMHcAFpWYIWBPRAwTEBWkX7xx+4yRRAuuqTL0zw2WB+1ThT1bXOXF" +
        "/SrzWR3ynhhimHludd3Zelv0Np9vHl3QajLer7XGFNXbd2rLacQtdL+Qv+W65p33Xd8Qf6c2IUZL//u0RJ2AAz4VQrV8QABbQNhB" +
        "r4wAFXIXAhnzAALrwt/DPmAAHKN1sm+ir+jk9fVZePRuZTdrku61zEN3//////////u5zvmTn6///////////fj76yWxI/Z9/4Mk" +
        "rA/TR0woIxLAKLOU2R8jDYA0Ewf4C+lpg0IDR5guYF1h3lrk1aiD5yHUkQMwoDEkrqub3s6KwlLYi7EOcgp7SeOU2kYR6KGZKGmp" +
        "lm7zcpeG5mFmJIvaRpaWXRpFyI9g7lEt01w58TuOSSA+cs+vBpRqZNCDnknslMTt601AyySszehW4TW2pb2B5MtHlHz1lx7VCIiH" +
        "v//////////sorJ7kV0lP//////////CsRQoYyZ6lWo2/u0vOHkCDDHEQT8wawBlMDdA+jAmQGIwFcAaMAaAMTAJAB8wA0AKEgAp" +
        "ybOeP45SqZl2Ka5G3Tupf8VekdNPOlcszPM6RNDLp0/zKaEZ+TJ+SzHZ8z0r/dJ58pa3T+/KWpc71r85DHKHlZSvZlT6S059yOdk" +
        "81v7F4YXlzDIEU4BkywjnlyvcY1QoJgkgCGCOBcsGXdDABZidcKjJhWp5HPreKnwULCKI0oPBJ4AB8BC6Uw3Y0WUFE0ybbidcR2q" +
        "Rt2FQohq4pa17n01GCimZtZVICa4VXeo4xzzCynQ43aAKZMLnBzjngRDR8nTIwPjEUFzoINkEBGF3F3xivuFoV2uY772ySM5sJJH" +
        "RP8U7J7lmnQbYP1Z+PUWyfSDcnlvfQt5VBpbt53ukrxd//u0ZJaPhANowId8YABfIMgx7wwADOwdBA/3IEmIDWEl7KBQ7v7vWcK+" +
        "nbM6f+l+d++5O6/47u2gPW1z5BgFFwqAOhENhBpY0EA5DCPBgPSk2TjEDR+lsSCEPjYu+eou+5fhKr1yoaxjc8M6jRPRohLkyAuZ" +
        "pvSOS1btqC51i0PBwusArRNAqaU9hu4aPoQrutRWDXepL7a4pd65EVRoITVca9g0NEtqOZagMng8OybNgCBTMDEC46gbkV8Kx3wQ" +
        "1CzCGeyXsVwe9WVHKL+j1qi17M1/A/lyRDkER67EqPbPS0+uZmCV1rb14Q0hP1R9Ck3Z9n9o/l9gf9G/bJ933HG4taPY1bd8TSRY" +
        "0PwJcs1KAawuC+cmQBLLMFk1MHIfvCu2iGSp7G2RvxUh5p65F/5fkexF5yzSlllm5tGqQ/y8ihHeNH5Mtioin8ObT2Pzl8z+Q+Zu" +
        "UzOfeEnna+lvsZkYInvmbuRHC9iObx7fz8zvrjjEJH8M4j/9zHuC6AyMoBVMDyA2Tw4DWRzTrDEC1pO6053WOOXpTEqqaQY0dzEd" +
        "VxBKNmpJmz6ZlXil70yTM4xVkl/8GiwHVphKaYIYZ69juna1yPySKRgjUlWnGIjctRnsNaUhlRVIuBgTI52wFpTJEhRjmFijRo5Q" +
        "5XakUaVaYvChy2GtLoMHcEjzQIR2ExPQDQMA+AVzvY6NMYkxYGjMaipjGI7SXS/8SODYqaDbBnz4R80P+LF+Hn5bTbcmuef2EdI7" +
        "C8yP1m5JHyn///u0ZNAP00IGwIP90AJuDcgQeyMWUFWy/g/oYsnAq+BF/AxZfzkK/O5kdP0eZWcp05rAfMjsKfQRZA0Ud3lsc7d1" +
        "EdeWoBfd0BlxhWUYAAOGsd9jAoRl8yW4LkMHACDDBegBwwIcA1MAlAZTAVwAtgjYAuACqTn8NcrcDxhJUzqQpcuvRRZGE2DigMGM" +
        "DEBju5SGS9JfIlLlz7AR97KWdJiDvkd7dGXKg2Y4qFe7+MU7NS1PNsry28Pi04VPjSYnq1yOrsxnFzPmrmce07ylTmRmzE+bg4Qn" +
        "QA22Ssj2fewOBY94zBiGDCeBnMGsEswawVzAFAMUxfpXqfd2mq/u8Y7qdb0ee9Xi/LKtjD20y/tp5SeW2b7ZlFzjXvOrG0tZ8vhz" +
        "+Zan7W6WcuH/r2hMQ18J7RLVuN8V63Lymy43fi3uEU+zu6+zLbue2mNiBZVzk3Hnd9U9lI+rLYWl/tRsNO5ub/GxlFrt64SC5EjK" +
        "aVC0w1cLOOB1OhjENwjE+epzeMXAGSzBoAB8wFcA9BQUgYAqAYGFIguEyYBOAMhgAuYBSAOGANgD1nwAoDbQBDACqlifBBcWWBih" +
        "yQXPGORMihBAtCFIiCqOTiZfdIMujqFzCyhyVut0VUE0jMc0c0miBEGMVtzyKZ445umRUipSIsTR08vZSCazRBBNI3YnTheSWXTF" +
        "JTpIulc0QL5mfNDA45mbGSzFE2SNjRE6m2gtKpzxgzLoIIO6dJ660noI3QZkakbOmtBpmtA0BIKv/8BG//u0ZPmABFhvQBV8YAKU" +
        "zWfhrxgAW7mJBhn4gAFMAyIXPDACFAyWL/+gLPCgjtAGEAAAN2A9cwXAHzVrAZMQsFwxZyxDCCAxQu6DgUbwYANee4w40tLEZdMw" +
        "RS3WVjm0J0KoV3q9Whj2nl7U/hjUVyT96rm0R9j/sR//7f/1LSUUxUxBTUUzLjEwMFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
        "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVT1ZdWE/858tM01I6DC0AE0wTUFcMDLAjDAqQGwwAwBJMA+APzAIQBwWAHkF" +
        "ZaAhgmQsTQxIoKYypm9yKmFKn8wiKYqqtlgwHlNpU4K9W5tChzW5SeHT8pPLQ0W9z1CCh7BfaHOKgAAysyqmM4RsYXyNZixBTGDM" +
        "ByXJUYLvPnQ2qWz7H2XipeAkGVTpskR4F/JJVYkn1q0VaMcpdO5tBGtrKtwtsQshd25uWa/v9J+tVhWeXbSvm3hmd5gdgPyYbzFW" +
        "LAikYGZmywCYLLU9J7anJMR4vF3iETnP1rTcVjLI1Ri4yxrWqcpcCFm1IBWlaw0YULsQ/NK0jG4smqklaMMjEXkHLaGAkVkWEhCO" +
        "Mni0oAAZDGHDmlXhR5i6IayYDMARhADcGALocABpYv2270UxJIMV3k7lu7eE8/MpDXhA5da+JPmDPshal4dyRNRoZVvJt6Rlu5FK" +
        "3N/amYJG8O8CVwPUetIR0yGzaTyAg2zsdBKECzNjlIiy1Z6T//u0ZL4PgykGwgd8AABJANhp7wwADDAdBg/vAkIjM1/J8w15GSsV" +
        "pORGQwo4YJao3lnlCzbpqdDkccJQ6rom1SpMQU1FMy4xMDCqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
        "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
        "qqqqqgQPIABmXfdYbX2lfGfriexgOAMIbHjmTPRiaiYgYHHYCmGcTjnGVU+iacQCxpjWTN7ra///7tn7//7d/+Md/+zvEA2TEvTE" +
        "tHANJUPgwZwSDGjMdQDIsqiMuiuQzuwRy4hPEIiKvuC0hzuRrT1rsSbUqFoU03SbffciV56/99D+XzLQyM6XPQ+cl2/L4XpqS0nN" +
        "6unrGj53uvDvM9jbwv91/jvNM+bxPyvI34KgXalZSG6l+w51hCXEaRuEgmDrAbZzsEasjnnUaRqdTWVNnFv10a/GmjQiKICKSr2X" +
        "vdo/oNr/pfRTRr39D1e022M7dlejTjOxXdQMiAGc/9QZfqG55/hWGJoDOYBICjrtdZK/9PUvXLmJ7amWTh9dBFCOOIEcNtl6MxYl" +
        "ECaeplRtlEFhgjT9V3HBYmZLoWRBsQxRTuLB/qjwO7K03FYgJFzmLso6C7M8olJ+neGTZFtg+i4QHfd09CLedZDDKczrrQzc762u" +
        "zSZvSMIkkzZzPbFy//u0ZL+FwggGw7P7wJBurVgReyMWCPAbDE/vIgKSuJ8J5Jm4epiBnAmtJD0Ssifs6GxZ8Q9pVWpJS5WpXRLG" +
        "YrJMQU1FMy4xMDCqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
        "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqo/NJpQMlUBejrniDw1gzW4sDN0UTJAODF8Lz8sNZoxR1ST7Clc+PQK" +
        "BIgbbk3KMDIsaa1zFiQs9a2rAh0q4XaOqMKkVoh+K1NcLOQlCUCrMcTekiPoRHPO6HyYhFHG31PbQtQbSkwAiQaWnI2mkjaSHTAv" +
        "ADg8iQcCqhqsAHyYW20dfXuvwi5XBtpDUnImMqriylqGMFe2ZleEMQsFq4+3a3F5sT6MDic5ymb1WsBF8M31OFb290T8nPof7plP" +
        "kN66C3zp5H//v////8BffKgG001mhuSKH4cj6aRkLAjn0jRwQSJTwssAIjLdo6PSFCD1rmFJAB6wCgrcDqhA9rz6D6930ZPV7f/9" +
        "Hs++zPf///S87m+pD50oiOxEx4wqAozNcDXEAzBXAXREooBEDyYWA1SnJ9yYwfnl2YpW4NTuXNQP0kZXVtE3ONae/5+ZdQpmt4mE" +
        "Vpd2SoCiow2YTxIne1qWK7bEofcKSy/h2s6K8xOcUi6UlXRZ5yDEdgSqszLlkjT9PJilbJRajVKTNgwuSSw6//u0ZMmAAzEGwYP9" +
        "yCBlYwhtdYMiSMgZDs/7YAJ1uJ8B7JhY1JoWciQ4ShZNnIxOEIRqcnTy0awg7QxcUXl4XtVMQU1FMy4xMDBVVVVVVVVVVVVVVVVV" +
        "VVVVVVVVVVVVVVVVVVVVVVVVVVVlAAMZF98TA4mLgyHAW3MA5A0zAZwI4wLABSMAeAJjAAABkDAG4hABUznksDV+yt5RwKFW77EK" +
        "qaO7v7er+/9dsizzqvxT6K/7av/3EBZQATvcofMwMno0lTuzHFFBMH8IYwnAbDBCAwEQBqJa22+aZSa/Pm2jpfJwyzdN3uY0x8gF" +
        "tDrm61dLbWy03ePDsrH31k///21X3uHbk93s+Y32djWqIb9v3e6x3aWrM8tiOV3x/n3zjV9tml/9jJVleI+6Zyt2DM74UV2rouSW" +
        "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" +
        "fLS57TESV3zZc9piJK75sue05JK6es1bTkxXb2NW05MXt7LW05MXt7LW05MXtrlracmL21y1tOTF7a5a2nJi9tZtbVpi9tZtbTkx" +
        "e2s2tpyYvbWbW1aYvbWbW1aYvbWbW1aYvVr1racmL1XetbTkxerXrW1acvfVTEFNRTMuMTAwVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
        "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
        "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
        "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
        "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
        "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV"
}

/// Option C hero: a morphing ring of white dots (size wave
/// travelling around it) with light bars pulsing in the empty
/// middle. Black/white silver only -- THEMIS accent.
struct DJDotRing: View {
    var playing: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                let base = min(size.width, size.height) * 0.36
                let dots = 110
                for i in 0..<dots {
                    let a = Double(i) / Double(dots) * 2 * Double.pi
                    // Morph: two slow lobes breathing around the ring.
                    let morph: Double = 1.0
                        + 0.16 * sin(a * 2 + t * 0.55)
                        + 0.10 * sin(a * 3 - t * 0.38)
                    let r = base * morph
                    let p = CGPoint(x: centre.x + cos(a) * r,
                                    y: centre.y + sin(a) * r * 0.92)
                    // Bright size-wave travelling around the ring.
                    let wave: Double = pow(0.5 + 0.5 * sin(a * 2 - t * 1.6), 3)
                    let radius: CGFloat = CGFloat(1.1 + 3.4 * wave)
                    let alpha: Double = 0.22 + 0.78 * wave
                    context.fill(
                        Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius,
                                               width: radius * 2, height: radius * 2)),
                        with: .color(.white.opacity(alpha)))
                }
                // Sparse particles outside the ring.
                for i in 0..<26 {
                    let seed = Double(i) * 2.399963
                    let a = seed + t * 0.02
                    let r = base * (1.25 + 0.35 * sin(seed * 7))
                    let p = CGPoint(x: centre.x + cos(a) * r,
                                    y: centre.y + sin(a) * r * 0.92)
                    context.fill(
                        Path(ellipseIn: CGRect(x: p.x - 1, y: p.y - 1, width: 2, height: 2)),
                        with: .color(.white.opacity(0.35)))
                }
                // Light bars in the middle, pulsing while playing.
                let bars = 13
                let barW: CGFloat = 3.5
                let gap: CGFloat = 9
                let totalW = CGFloat(bars) * barW + CGFloat(bars - 1) * gap
                for i in 0..<bars {
                    let phase: Double = Double(i) * 0.85
                    let amp: Double = playing ? (0.35 + 0.65 * abs(sin(t * 2.6 + phase))) : 0.3
                    let taper: Double = 1.0 - abs(Double(i) - 6.0) / 9.0
                    let h: CGFloat = CGFloat(14.0 + 34.0 * amp * taper)
                    let x: CGFloat = centre.x - totalW / 2 + CGFloat(i) * (barW + gap)
                    context.fill(
                        Path(roundedRect: CGRect(x: x, y: centre.y - h / 2,
                                                 width: barW, height: h),
                             cornerRadius: barW / 2),
                        with: .color(.white))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
