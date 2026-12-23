import Foundation
import AVFoundation

/// DJ voice (Excel 2026-12-20 build153 report: "This isn't the
/// voice I chose / And it's not instant" + song ticks silent).
///
/// Root causes fixed here, generally:
/// 1. WRONG VOICE: dynamic lines are a server cache miss first
///    time; synth takes 15-30s on the 1-CPU box, the old client
///    polled once after 3s then fell back to on-device system TTS
///    -- a different voice Excel never chose. Brian (server
///    Edge voice) is the DJ voice; on-device system TTS is now
///    only the never-silent fallback when a Brian line fails
///    or times out (Claude DJ spec), never the first choice.
/// 2. NOT INSTANT: the request fired at speak time. Now the exact
///    opening line is prefetched when the Home DJ card appears
///    (stable per-launch seed, so prefetch line == tap line while
///    the queue is unchanged), pivot lines are pre-generated
///    server-side, and speak() only waits a short grace over the
///    heartbeat. If synth is still not ready, music starts and
///    the voice JOINS over ducked music when ready, bounded;
///    past the bound the on-device fallback speaks the line.
/// 3. SONG TICKS SILENT: the old voice session was
///    .spokenAudio + .duckOthers and was never restored, leaving
///    the music player ducked while its position advanced. Voice
///    now uses the SAME .playback/.default session as music (the
///    caller pauses music under the line, so no ducking option is
///    needed), and finish/stop restores that session explicitly.
/// How often the DJ talks (Claude DJ spec): Off never, Less
/// every 2nd mini-set (sets 1, 3, 5... so the opening still
/// talks), Normal before every mini-set. Persisted; the DJ
/// screen pills and Settings -> Playback write the same key.
enum DJTalkMode: String, CaseIterable {
    case off, less, normal

    static let defaultsKey = "themis.djTalk"

    static var current: DJTalkMode {
        DJTalkMode(rawValue: UserDefaults.standard.string(
            forKey: defaultsKey) ?? "normal") ?? .normal
    }

    var label: String {
        switch self {
        case .off: return "Off"
        case .less: return "Less"
        case .normal: return "Normal"
        }
    }

    func allows(set setNumber: Int) -> Bool {
        switch self {
        case .off: return false
        case .less: return setNumber % 2 == 1
        case .normal: return true
        }
    }
}

@MainActor
final class DJVoice: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    static let shared = DJVoice()

    /// Stable per launch so the Home prefetch and the DJ tap build
    /// the identical line (same template) for the same queue.
    let sessionSeed = Int.random(in: 0..<1000)

    /// Duck/unduck hooks wired by DJView to the music player, used
    /// only when the voice joins after music already started.
    var onDuck: (() -> Void)?
    var onUnduck: (() -> Void)?

    private var audioPlayer: AVAudioPlayer?
    private var continuation: CheckedContinuation<Void, Never>?
    /// On-device fallback voice, used ONLY when the server Brian
    /// line fails or times out, so the DJ is never silent. A
    /// plain system voice, no cloning (Claude DJ spec).
    private let synthesizer = AVSpeechSynthesizer()
    private var speechContinuation: CheckedContinuation<Void, Never>?
    private var speechWatchdog: Task<Void, Never>?
    private var generation = 0
    private var watchdog: Task<Void, Never>?
    private var joinTask: Task<Void, Never>?

    /// Exact-line audio cache + in-flight dedupe, so prefetch,
    /// speak and join share one request per line.
    private var cache: [String: Data] = [:]
    private var inFlight: [String: Task<Data?, Never>] = [:]

    // MARK: - Prefetch (Home DJ card appear / queue known)

    /// Warm the exact opening line for the current queue in the
    /// background. Server synth is load-guarded and serialized;
    /// this fires once per distinct line.
    func prefetchOpening() {
        // Build 156: prefetch the fixed generic opening too, so
        // it is in the client + server cache before the tap and
        // plays instantly over the heartbeat/music. The dynamic
        // artist line joins ducked when its synth lands; music
        // never waits for either.
        prefetch(DJLines.genericOpening)
        guard let line = DJLines.openingForCurrentQueue(seed: sessionSeed)
        else { return }
        prefetch(line)
    }

    /// Opening sequence, music already playing (caller starts it
    /// first): dynamic line at once if cached; else the cached
    /// generic opening instantly, then the dynamic line joins
    /// ducked when ready. Nothing here blocks music -- uncached
    /// lines join over ducked music when synth lands, bounded by
    /// the fetch retries; on-device fallback only on failure.
    func speakOpening(dynamic: String) {
        guard DJTalkMode.current != .off else { return }
        stopCurrent()
        generation += 1
        let gen = generation
        let generic = DJLines.genericOpening
        if let data = cache[dynamic] {
            joinTask = Task { [weak self] in
                guard let self, gen == self.generation else { return }
                self.onDuck?()
                let played = await self.play(data, gen: gen)
                if !played, gen == self.generation {
                    await self.speakOnDevice(dynamic, gen: gen)
                }
                if gen == self.generation { self.onUnduck?() }
            }
            return
        }
        // Generic only when ALREADY cached (prefetched from
        // Home): a cold generic synth must never queue ahead of
        // the dynamic Brian line. Uncached generic is skipped;
        // the dynamic line joins ducked when it lands.
        let genericCached = cache[generic]
        if genericCached == nil { prefetch(generic) }
        let dynamicTask = fetchTask(for: dynamic)
        joinTask = Task { [weak self] in
            guard let self else { return }
            var genericPlayed = false
            if let data = genericCached,
               gen == self.generation, !Task.isCancelled {
                self.onDuck?()
                genericPlayed = await self.play(data, gen: gen)
                if gen == self.generation { self.onUnduck?() }
            }
            // Brian gets a bounded window to land; past it the
            // line is spoken on-device instead of never. When
            // the generic opening already talked, a failed
            // dynamic line stays silent rather than repeating
            // the greeting in a second voice.
            let data = await Self.fetchWithin(dynamicTask, seconds: 10)
            guard gen == self.generation, !Task.isCancelled else { return }
            if let data {
                self.onDuck?()
                let played = await self.play(data, gen: gen)
                if !played, !genericPlayed, gen == self.generation {
                    await self.speakOnDevice(dynamic, gen: gen)
                }
                if gen == self.generation { self.onUnduck?() }
            } else if !genericPlayed {
                self.onDuck?()
                await self.speakOnDevice(dynamic, gen: gen)
                if gen == self.generation { self.onUnduck?() }
            }
        }
    }

    func prefetch(_ line: String) {
        _ = fetchTask(for: line)
    }

    private func fetchTask(for line: String) -> Task<Data?, Never> {
        if let data = cache[line] {
            return Task { data }
        }
        if let task = inFlight[line] { return task }
        let task = Task<Data?, Never> { [weak self] in
            // wait=25 lets the server finish synth in one request;
            // 503 (load guard) / 202 retry a few times, bounded.
            for attempt in 0..<4 {
                if Task.isCancelled { return nil }
                let (data, status) = await Self.fetchVoice(line)
                if status == 200, let data {
                    await MainActor.run { self?.cache[line] = data }
                    return data
                }
                if attempt < 3 {
                    try? await Task.sleep(for: .seconds(status == 503 ? 6 : 3))
                }
            }
            return nil
        }
        inFlight[line] = task
        Task { [weak self] in
            _ = await task.value
            await MainActor.run { self?.inFlight[line] = nil }
        }
        return task
    }

    // MARK: - Speak (Brian first, instant or join, TTS fallback)

    /// Speak one line if its audio is ready within `grace`
    /// seconds (the heartbeat covers this). Returns true when the
    /// line played. When not ready, returns false at once so the
    /// caller starts music, and the voice joins over ducked music
    /// as soon as synth lands (bounded); a failed/timed-out
    /// line is spoken on-device so the DJ is never silent.
    @discardableResult
    func speak(_ line: String, grace: Double = 2.2) async -> Bool {
        guard DJTalkMode.current != .off else { return false }
        stopCurrent()
        generation += 1
        let gen = generation
        let task = fetchTask(for: line)
        let data: Data?
        if let cached = cache[line] {
            data = cached
        } else {
            data = await withTaskGroup(of: Data?.self) { group in
                group.addTask { await task.value }
                group.addTask {
                    try? await Task.sleep(for: .seconds(grace))
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first
            }
        }
        guard gen == generation, !Task.isCancelled else { return false }
        if let data {
            // Build 156: music is already playing (never paused
            // for voice); duck under the line, restore after.
            onDuck?()
            let played = await play(data, gen: gen)
            if !played, gen == generation {
                await speakOnDevice(line, gen: gen)
            }
            if gen == generation { onUnduck?() }
            return true
        }
        // Not ready: music starts now, Brian joins when ready
        // within a bounded window; past it (server voice failed
        // or timed out) the line is spoken on-device so the DJ
        // is never silent. A late Brian fetch still caches for
        // next time but never talks over the fallback.
        joinTask = Task { [weak self] in
            guard let self else { return }
            let data = await Self.fetchWithin(task, seconds: 10)
            guard gen == self.generation, !Task.isCancelled else { return }
            self.onDuck?()
            if let data {
                let played = await self.play(data, gen: gen)
                if !played, gen == self.generation {
                    await self.speakOnDevice(line, gen: gen)
                }
            } else {
                await self.speakOnDevice(line, gen: gen)
            }
            if gen == self.generation { self.onUnduck?() }
        }
        return false
    }

    /// Race a voice fetch against a deadline: nil means the
    /// server line did not land in time (fallback territory).
    private static func fetchWithin(
        _ task: Task<Data?, Never>, seconds: Double
    ) async -> Data? {
        await withTaskGroup(of: Data?.self) { group in
            group.addTask { await task.value }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// Speak one line with the on-device system voice. Only a
    /// fallback for a failed/timed-out Brian line; ducking is
    /// the caller's, same as the server voice path.
    private func speakOnDevice(_ line: String, gen: Int) async {
        guard gen == generation, !line.isEmpty,
              !AVAudioSession.sharedInstance()
                .secondaryAudioShouldBeSilencedHint else { return }
        restoreMusicSession(activate: true)
        let utterance = AVSpeechUtterance(string: line)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-GB")
            ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = 0.52
        utterance.pitchMultiplier = 0.92
        utterance.volume = 1
        synthesizer.delegate = self
        let words = line.split(separator: " ").count
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            speechContinuation = cont
            speechWatchdog = Task { [weak self] in
                try? await Task.sleep(
                    for: .seconds(max(4, Double(words) * 0.55 + 3)))
                guard !Task.isCancelled else { return }
                self?.finishSpeech()
            }
            synthesizer.speak(utterance)
        }
    }

    private func finishSpeech() {
        speechWatchdog?.cancel(); speechWatchdog = nil
        speechContinuation?.resume(); speechContinuation = nil
    }

    /// Stop talking now (DJ closed / new line). Any awaiter returns
    /// and the music session is restored, never left ducked.
    func stop() {
        generation += 1
        joinTask?.cancel(); joinTask = nil
        stopCurrent()
        restoreMusicSession()
        // Hiccup-then-mute (Excel 2026-12-23, End Of Summer):
        // closing DJ / ending the session while Brian was talking
        // or joining bumped the generation, so the pending
        // `if gen == generation { onUnduck?() }` in the join task
        // never fired and the music stayed ducked at 7% while the
        // position kept advancing. Stopping the voice must always
        // hand the volume back, whatever the generation.
        onUnduck?()
    }

    private func stopCurrent() {
        watchdog?.cancel(); watchdog = nil
        audioPlayer?.stop(); audioPlayer = nil
        continuation?.resume(); continuation = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        finishSpeech()
    }

    private func finish(gen: Int) {
        guard gen == generation else { return }
        watchdog?.cancel(); watchdog = nil
        audioPlayer?.stop(); audioPlayer = nil
        continuation?.resume(); continuation = nil
        restoreMusicSession()
    }

    /// Same session config as Player.activateSession: voice and
    /// music share one .playback/.default session. Balanced:
    /// finishing/stopping only reactivates when no primary other
    /// audio sounds; speaking a requested line (activate: true)
    /// may take audio like an explicit play tap.
    private func restoreMusicSession(activate: Bool = false) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        if activate || !session.secondaryAudioShouldBeSilencedHint {
            try? session.setActive(true)
        }
    }

    /// True when the line actually sounded; false lets the
    /// caller fall back to the on-device voice.
    @discardableResult
    private func play(_ data: Data, gen: Int) async -> Bool {
        guard let player = try? AVAudioPlayer(data: data),
              player.duration > 0.3 else { return false }
        // Late-joining line after listener moved to call/other
        // player: skip, never fight. Caller onUnduck still runs;
        // returning false may trigger on-device fallback, which
        // has the same hint guard and also stays silent.
        guard !AVAudioSession.sharedInstance()
            .secondaryAudioShouldBeSilencedHint else { return false }
        restoreMusicSession(activate: true)
        audioPlayer = player
        player.delegate = self
        player.volume = 1
        player.prepareToPlay()
        if !player.play() {
            // Cold session: activation can fail once while another
            // app lets go of audio. Re-activate and retry once
            // instead of silently dropping the DJ voice.
            restoreMusicSession(activate: true)
            player.prepareToPlay()
            guard player.play() else { audioPlayer = nil; return false }
        }
        await waitForFinish(gen: gen, cap: player.duration + 3)
        return true
    }

    private static func fetchVoice(_ line: String) async -> (Data?, Int) {
        var components = URLComponents(
            url: API.base.appendingPathComponent("dj/voice"),
            resolvingAgainstBaseURL: false)
        var items = [URLQueryItem(name: "text", value: line),
                     URLQueryItem(name: "wait", value: "25")]
        if let token = API.sessionToken() {
            items.append(URLQueryItem(name: "t", value: token))
        }
        components?.queryItems = items
        guard let url = components?.url else { return (nil, 0) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        if let token = API.sessionToken() {
            request.setValue("themis_session=\(token)", forHTTPHeaderField: "Cookie")
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 32
        config.waitsForConnectivity = false
        do {
            let (body, response) = try await URLSession(configuration: config).data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (status == 200 && body.count > 2_000 ? body : nil, status)
        } catch {
            return (nil, 0)
        }
    }

    private func waitForFinish(gen: Int, cap: Double) async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            continuation = cont
            watchdog = Task { [weak self] in
                try? await Task.sleep(for: .seconds(cap))
                guard !Task.isCancelled else { return }
                self?.finish(gen: gen)
            }
        }
    }

    // MARK: - Delegates

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in finish(gen: generation) }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in finish(gen: generation) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in finishSpeech() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in finishSpeech() }
    }
}

/// Dynamic DJ lines from the real queue (ported from dj_lines.py):
/// real artists + count slots, rotating templates, pronunciation
/// fixes for TTS. Display text in the UI stays the original names.
enum DJLines {
    /// Fixed generic opening: one exact line, prefetched from
    /// Home, server-cached after first synth, so the DJ speaks
    /// instantly even when the dynamic artist line is a cold
    /// synth (Edge rate-limit made it land 5.5 min late,
    /// 2026-12-21 16:01).
    static let genericOpening =
        "Hi, I'm your DJ. Tons of songs coming up. Let's go."

    private static let pronounce: [String: String] = [
        "fakemink": "fake mink", "QKReign": "Q K Reign", "VIØXS": "vee ox",
        "jnhygs": "jin higgs", "Odetari": "oh deh tah ree",
        "Asake": "ah sah keh", "jutsu": "joot soo",
    ]

    static func say(_ name: String) -> String { pronounce[name] ?? name }

    static func opening(artists: [String], count: Int, seed: Int) -> String {
        let hour = Calendar.current.component(.hour, from: Date())
        let a = artists.first.map(say) ?? "your next song"
        let b = artists.count > 1 ? say(artists[1]) : a
        let n = max(count, artists.count)
        if hour >= 22 || hour < 5 {
            let lines = [
                "Hi, I'm your DJ. It's late, so we're keeping it smooth. \(n) songs lined up, starting with \(a). Let's go.",
                "Hi, I'm your DJ. Night mode. \(a) first, then \(b). Tap switch if you want it faster.",
            ]
            return lines[seed % lines.count]
        }
        let lines = [
            "Hi, I'm your DJ. We got tons of songs coming up. Starting with \(a), then \(b) next. Let's go.",
            "Hi, I'm your DJ. \(n) songs lined up, starting with \(a). If the vibe changes, just tap switch.",
            "Hi, I'm your DJ. First up \(a), then \(b). Same scene, same energy.",
        ]
        return lines[seed % lines.count]
    }

    /// The exact opening line DJView will speak for the queue as
    /// it stands now -- used to prefetch its am_echo audio when
    /// the Home DJ card appears, so the tap speaks instantly.
    /// Nil when nothing is queued yet (line depends on the feed
    /// DJView fetches; that path joins over ducked music instead).
    @MainActor
    static func openingForCurrentQueue(seed: Int) -> String? {
        let player = Player.shared
        guard let current = player.current else { return nil }
        var artists = [current.displayArtist]
        var seen: Set<String> = [current.displayArtist.lowercased()]
        var upcoming = 0
        if player.index + 1 < player.queue.count {
            for t in player.queue[(player.index + 1)...] {
                upcoming += 1
                if artists.count < 2,
                   seen.insert(t.displayArtist.lowercased()).inserted {
                    artists.append(t.displayArtist)
                }
            }
        }
        return opening(artists: artists, count: upcoming + 1, seed: seed)
    }

    /// Commentary before a later mini-set when the server sent
    /// none: built from the set's real artists, rotating, never
    /// invented counts. Server commentary always wins over this.
    static func setCommentary(artists: [String], set setNumber: Int,
                              seed: Int) -> String {
        let a = artists.first.map(say) ?? "more of this"
        let b = artists.count > 1 ? say(artists[1]) : a
        let lines = [
            "Next set. \(a) leads it, \(b) right behind. Keep it locked.",
            "Alright, new set coming up. Starting with \(a), then \(b).",
            "Set \(setNumber). \(a) first, \(b) after that. Same energy.",
            "Rolling into the next set. \(a), then \(b). Let's go.",
        ]
        return lines[abs(seed + setNumber) % lines.count]
    }

    static func pivot(label: String, seed: Int) -> String {
        let lines = [
            "Switching it up. \(label) coming up.",
            "Alright, new direction. \(label), let's go.",
            "Not feeling that one? \(label) next.",
        ]
        return lines[seed % lines.count]
    }
}
