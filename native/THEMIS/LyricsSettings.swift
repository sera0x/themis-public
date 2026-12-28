import SwiftUI
import CryptoKit

/// The Translate / Meanings switches for the lyrics panel. They used to
/// live as pills on the panel itself; the user asked for them in the
/// Now Playing three-dot (...) pop-up instead, so the state is shared
/// between the panel (which reads it) and the action sheet (which
/// toggles it). Translation is off until asked -- most of the catalogue
/// is already English. Meanings are on by default.
/// The languages Translate lyrics can target. The server takes the
/// language name (Groq `target_lang`, default English) and caches per
/// language, so every name here must be short (the /lyrics `translate`
/// param is max 10 chars -- "Portuguese" is exactly 10). Nigerian
/// languages are in the list because that is where the user listens.
enum TranslateLanguage: String, CaseIterable, Identifiable {
    case english = "English"
    case spanish = "Spanish"
    case french = "French"
    case portuguese = "Portuguese"
    case german = "German"
    case italian = "Italian"
    case japanese = "Japanese"
    case korean = "Korean"
    case yoruba = "Yoruba"
    case igbo = "Igbo"
    case hausa = "Hausa"
    case pidgin = "Pidgin"
    var id: String { rawValue }
}

@MainActor
@Observable
final class LyricsSettings {
    static let shared = LyricsSettings()
    private static let languageKey = "themis.translateLanguage"
    var translateOn = false
    var meaningsOn = true
    /// The language Translate lyrics targets. Remembered in UserDefaults
    /// so the choice survives a force-close and is the default next time.
    /// Stored, not computed: @Observable only publishes changes to
    /// stored properties, so this used to be a computed UserDefaults
    /// wrapper -- tapping a language wrote the value but no view was
    /// told, the chip highlight never moved and the lyrics panel's
    /// onChange only fired on an incidental re-render, so the tap
    /// looked dead for seconds. As a stored property the setter
    /// publishes at once, the highlight moves and the panel reloads
    /// in the new language.
    var translateLanguage: String = UserDefaults.standard.string(forKey: LyricsSettings.languageKey) ?? TranslateLanguage.english.rawValue {
        didSet { UserDefaults.standard.set(translateLanguage, forKey: Self.languageKey) }
    }
}

/// Does this track actually have lyrics? The /lyrics endpoint is the
/// source of truth: a track has lyrics when the payload is available
/// and has timed lines or plain text. The Translate lyrics, Meanings
/// and Share lyrics rows in the three-dot menu consult this, so the
/// user never taps one of them on a track that has none. Results are
/// cached per video id for the session, so opening the sheet twice
/// does not fetch twice; the lyrics panel publishes its own result
/// too, so a track whose lyrics are already on screen is instant.
@MainActor
@Observable
final class LyricsAvailability {
    static let shared = LyricsAvailability()

    enum State {
        case unknown
        case hasLyrics
        case noLyrics
    }

    private var cache: [String: State] = [:]

    func state(for track: Track) -> State {
        guard let vid = track.videoId else { return .noLyrics }
        return cache[vid] ?? .unknown
    }

    func record(videoId: String, hasLyrics: Bool) {
        cache[videoId] = hasLyrics ? .hasLyrics : .noLyrics
    }

    /// The full lyrics payload per track, cached in memory AND on
    /// disk (bundle197) so opening the lyrics panel is instant --
    /// no spinner -- even after a relaunch. Keyed by track id +
    /// normalized title/artist + translate language + meanings
    /// flag, because the payload differs by those and duplicate
    /// uploads share a title/artist under different ids.
    private var payloadCache: [String: LyricsPayload] = [:]

    private func cacheKey(videoId: String, title: String, artist: String,
                          translate: String?, meanings: Bool) -> String {
        let norm = { (s: String) in
            s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return "\(videoId)|\(norm(title))|\(norm(artist))|\(translate ?? "")|\(meanings)"
    }

    private func legacyKey(videoId: String, translate: String?, meanings: Bool) -> String {
        "\(videoId)|\(translate ?? "")|\(meanings)"
    }

    // MARK: Disk cache (Application Support/ThemisLyricsCache)

    nonisolated private static var diskDir: URL? {
        guard let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let dir = base.appendingPathComponent("ThemisLyricsCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func diskURL(forKey key: String) -> URL? {
        let hash = SHA256.hash(data: Data(key.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return Self.diskDir?.appendingPathComponent("\(hash).json")
    }

    private func diskPayload(forKey key: String) -> LyricsPayload? {
        guard let url = diskURL(forKey: key),
              let data = try? Data(contentsOf: url),
              let payload = try? JSONDecoder().decode(LyricsPayload.self, from: data)
        else { return nil }
        return payload
    }

    private func writeDisk(payload: LyricsPayload, forKey key: String) {
        guard let url = diskURL(forKey: key),
              let data = try? JSONEncoder().encode(payload) else { return }
        // Off the main actor: small JSON, but never block playback
        // or a panel open on file IO. Prune past 400 entries.
        Task.detached(priority: .utility) {
            try? data.write(to: url, options: .atomic)
            if let dir = Self.diskDir,
               let files = try? FileManager.default.contentsOfDirectory(
                   at: dir, includingPropertiesForKeys: [.contentModificationDateKey]),
               files.count > 400 {
                let sorted = files.sorted {
                    let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?
                        .contentModificationDate ?? .distantPast
                    let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?
                        .contentModificationDate ?? .distantPast
                    return a < b
                }
                for f in sorted.prefix(files.count - 400) {
                    try? FileManager.default.removeItem(at: f)
                }
            }
        }
    }

    /// Exact-variant payload for a track: memory, then disk.
    func payload(for track: Track, translate: String?, meanings: Bool) -> LyricsPayload? {
        guard let vid = track.videoId, !vid.isEmpty else { return nil }
        let key = cacheKey(videoId: vid, title: track.title, artist: track.artist,
                           translate: translate, meanings: meanings)
        if let hit = payloadCache[key] { return hit }
        if let hit = payloadCache[legacyKey(videoId: vid, translate: translate, meanings: meanings)] {
            return hit
        }
        if let hit = diskPayload(forKey: key) {
            // Bundle198: meanings payloads expire after 7 days
            // so a better server meanings model actually reaches
            // songs already cached on disk. Plain lyrics never
            // expire -- the words do not change.
            if meanings, let url = diskURL(forKey: key),
               let modified = (try? url.resourceValues(
                   forKeys: [.contentModificationDateKey]))?
                   .contentModificationDate,
               Date().timeIntervalSince(modified) > 7 * 24 * 3600 {
                return nil
            }
            payloadCache[key] = hit
            return hit
        }
        return nil
    }

    /// Best cached payload for the panel: the exact variant when
    /// present, else the plain (no translate/meanings) payload --
    /// the words are identical, so the panel renders instantly
    /// and enrichment refreshes silently behind it. This is the
    /// bundle197 spinner fix: the next track was preloaded plain
    /// while the panel asked for the meanings variant, a cache
    /// miss that fetched again behind a spinner at 0:35.
    func cachedPayload(for track: Track, translate: String?,
                       meanings: Bool) -> (payload: LyricsPayload, exact: Bool)? {
        if let exact = payload(for: track, translate: translate, meanings: meanings) {
            return (exact, true)
        }
        if translate != nil || meanings,
           let plain = payload(for: track, translate: nil, meanings: false) {
            return (plain, false)
        }
        return nil
    }

    func store(payload: LyricsPayload, track: Track, translate: String?, meanings: Bool) {
        // Never cache a plain miss: background instrumental
        // classification upgrades it ~20s later (build 124).
        if payload.noLyricsReason == "not_found" { return }
        guard let vid = track.videoId, !vid.isEmpty else { return }
        let key = cacheKey(videoId: vid, title: track.title, artist: track.artist,
                           translate: translate, meanings: meanings)
        payloadCache[key] = payload
        payloadCache[legacyKey(videoId: vid, translate: translate, meanings: meanings)] = payload
        writeDisk(payload: payload, forKey: key)
    }

    func payload(for videoId: String, translate: String?, meanings: Bool) -> LyricsPayload? {
        payloadCache[legacyKey(videoId: videoId, translate: translate, meanings: meanings)]
    }

    func store(payload: LyricsPayload, videoId: String, translate: String?, meanings: Bool) {
        if payload.noLyricsReason == "not_found" { return }
        payloadCache[legacyKey(videoId: videoId, translate: translate, meanings: meanings)] = payload
    }

    /// Tracks with a preload already in flight, so the current
    /// track, the next track and a panel open never fetch the
    /// same song twice at once.
    private var preloadInFlight: Set<String> = []

    /// Preload one track's lyrics into the payload cache (build
    /// 104: current AND next, so opening the panel -- and the
    /// track change itself -- never waits on the provider chain).
    /// Fetches the variant the panel will actually ask for (the
    /// live Translate/Meanings settings), and stores it under the
    /// plain key too: a translated/meanings payload carries the
    /// same timed lines, so the lock screen and the three-dot
    /// menu read it without a second fetch. One fetch per track
    /// per variant; a cached variant is never re-fetched. A
    /// failed fetch stays unknown and may retry on a later
    /// preload -- it never records "no lyrics".
    func preload(track: Track, enrich: Bool = true) async {
        guard let vid = track.videoId, !vid.isEmpty else { return }
        let settings = LyricsSettings.shared
        let translate = enrich && settings.translateOn ? settings.translateLanguage : nil
        let meanings = enrich && settings.meaningsOn
        if let cached = payload(for: track, translate: translate, meanings: meanings) {
            // Keep the plain key warm from the richer variant.
            if payload(for: track, translate: nil, meanings: false) == nil {
                store(payload: cached, track: track, translate: nil, meanings: false)
            }
            return
        }
        // Bundle197: in-flight is per VARIANT, not per track. The
        // old per-video-id guard let a plain next-track preload
        // block the enriched fetch when that track started, so
        // the panel missed its meanings variant and spun.
        let flightKey = cacheKey(videoId: vid, title: track.title, artist: track.artist,
                                 translate: translate, meanings: meanings)
        guard !preloadInFlight.contains(flightKey) else { return }
        preloadInFlight.insert(flightKey)
        defer { preloadInFlight.remove(flightKey) }
        do {
            let payload = try await API.shared.lyrics(
                videoId: vid, title: track.title, artist: track.artist,
                durationMs: track.durationMs ?? 0,
                translate: translate, meanings: meanings)
            store(payload: payload, track: track, translate: translate, meanings: meanings)
            store(payload: payload, track: track, translate: nil, meanings: false)
            let text = (payload.plain ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            record(videoId: vid, hasLyrics: payload.available && (!payload.lines.isEmpty || !text.isEmpty))
        } catch {
            // Stay unknown; the menu rows stay disabled.
        }
    }

    /// Ask the server once per track (cached after). A failed fetch
    /// stays unknown -- the rows show disabled, never a wrong answer.
    func check(track: Track) async {
        await preload(track: track)
    }
}
