import Foundation
import AVFoundation

/// DJ voice (Excel 2026-12-20: "The voice isnt talking" -- build 148
/// shipped text + opening sound only, the voice was never wired).
///
/// Route, in order, so the DJ ALWAYS talks and music is never blocked:
/// 1. Server Kokoro voice (Excel's pick: Kokoro5 am_echo):
///    GET https://themis.dkit.name.ng/dj/voice?text=<line>&wait=0
///    with the session cookie + ?t= token, exactly like /audio.
///    Live contract (2026-12-20): 200 audio/mpeg (cache hit is
///    instant, common greetings pre-generated), 202 pending
///    (retry after 3s), 503 busy. Synth can take ~20s under load,
///    so: request early with wait=0, poll a 202 once after 3s, and
///    if it is not ready by speak-time fall through to TTS.
/// 2. On-device system TTS (AVSpeechSynthesizer, smooth male,
///    rate 0.48, pitch 0.92) -- free, offline, instant.
/// speak() returns when the line finishes, or on a watchdog timeout
/// if anything wedges, so the caller can always start playback.
@MainActor
final class DJVoice: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    static let shared = DJVoice()

    private let synth = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var continuation: CheckedContinuation<Void, Never>?
    private var generation = 0
    private var watchdog: Task<Void, Never>?

    override init() {
        super.init()
        synth.delegate = self
    }

    /// Speak one dynamic line. Music must already be paused/ducked
    /// by the caller; playback starts when this returns.
    func speak(_ line: String) async {
        stopCurrent()  // a new line replaces any line still talking
        generation += 1
        let gen = generation
        activateSpokenSession()
        if await speakFromServer(line, gen: gen) { return }
        guard gen == generation, !Task.isCancelled else { return }
        await speakOnDevice(line, gen: gen)
    }

    /// Stop talking now (DJ closed / new line). Any awaiter returns.
    func stop() {
        generation += 1
        stopCurrent()
    }

    private func stopCurrent() {
        watchdog?.cancel(); watchdog = nil
        audioPlayer?.stop(); audioPlayer = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        continuation?.resume(); continuation = nil
    }

    private func finish(gen: Int) {
        guard gen == generation else { return }
        watchdog?.cancel(); watchdog = nil
        audioPlayer?.stop(); audioPlayer = nil
        continuation?.resume(); continuation = nil
    }

    private func activateSpokenSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio,
                                 options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
    }

    // MARK: - 1. Server Kokoro voice

    private func speakFromServer(_ line: String, gen: Int) async -> Bool {
        // wait=0: never hold the line hostage to a slow synth.
        // 200 -> play it. 202 -> poll once after retry_after (3s).
        // 503 / error / still pending -> on-device TTS speaks now;
        // the server keeps synthesising and caches for next time.
        for attempt in 0..<2 {
            guard gen == generation, !Task.isCancelled else { return false }
            let (data, status) = await fetchVoice(line)
            if status == 200, let data,
               let player = try? AVAudioPlayer(data: data),
               player.duration > 0.3 {
                audioPlayer = player
                player.delegate = self
                player.prepareToPlay()
                guard player.play() else { audioPlayer = nil; return false }
                await waitForFinish(gen: gen, cap: player.duration + 3)
                return true
            }
            if status != 202 || attempt == 1 { return false }
            try? await Task.sleep(for: .seconds(3))
        }
        return false
    }

    private func fetchVoice(_ line: String) async -> (Data?, Int) {
        var components = URLComponents(
            url: API.base.appendingPathComponent("dj/voice"),
            resolvingAgainstBaseURL: false)
        var items = [URLQueryItem(name: "text", value: line),
                     URLQueryItem(name: "wait", value: "0")]
        if let token = API.sessionToken() {
            items.append(URLQueryItem(name: "t", value: token))
        }
        components?.queryItems = items
        guard let url = components?.url else { return (nil, 0) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        if let token = API.sessionToken() {
            request.setValue("themis_session=\(token)", forHTTPHeaderField: "Cookie")
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 6
        config.waitsForConnectivity = false
        do {
            let (body, response) = try await URLSession(configuration: config).data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (status == 200 && body.count > 2_000 ? body : nil, status)
        } catch {
            return (nil, 0)
        }
    }

    // MARK: - 2. On-device system TTS (always talks)

    private func speakOnDevice(_ line: String, gen: Int) async {
        let utterance = AVSpeechUtterance(string: line)
        utterance.voice = smoothMaleVoice()
        utterance.rate = 0.48
        utterance.pitchMultiplier = 0.92
        utterance.volume = 1.0
        synth.speak(utterance)
        // ~11 chars/sec at this rate, plus slack; capped so a wedged
        // synthesizer can never hold the music hostage.
        let cap = min(18.0, max(5.0, Double(line.count) / 11.0 + 3.0))
        await waitForFinish(gen: gen, cap: cap)
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
    }

    private func smoothMaleVoice() -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") }
        let maleNames = ["Aaron", "Arthur", "Daniel", "Fred", "Alex", "Tom", "Oliver"]
        func isMale(_ v: AVSpeechSynthesisVoice) -> Bool {
            maleNames.contains { v.name.contains($0) }
        }
        return voices.sorted { a, b in
            if a.quality.rawValue != b.quality.rawValue {
                return a.quality.rawValue > b.quality.rawValue
            }
            return isMale(a) && !isMale(b)
        }.first ?? AVSpeechSynthesisVoice(language: "en-US")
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
        Task { @MainActor in finish(gen: generation) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in finish(gen: generation) }
    }
}

/// Dynamic DJ lines from the real queue (ported from dj_lines.py):
/// real artists + count slots, rotating templates, pronunciation
/// fixes for TTS. Display text in the UI stays the original names.
enum DJLines {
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

    static func pivot(label: String, seed: Int) -> String {
        let lines = [
            "Switching it up. \(label) coming up.",
            "Alright, new direction. \(label), let's go.",
            "Not feeling that one? \(label) next.",
        ]
        return lines[seed % lines.count]
    }
}
