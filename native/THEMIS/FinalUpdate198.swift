import SwiftUI
import UIKit

// Bundle198 final update (Excel-approved improvements; downloads
// auto-top-songs explicitly excluded -- nothing here downloads a
// song the user did not ask for). Patterns only: Spotify-style
// private session / hide song / Release Radar / Daylist shapes,
// THEMIS look and endpoints.

// MARK: - Private session

/// Spotify pattern: listening that does not count. While on, play
/// events, impressions and the server now-playing report are all
/// suppressed at their single choke points (API.markEvent and
/// Player.reportNowPlayingToServer), so taste, history, Blend /
/// Circle presence and the profile bubble never see it. Session
/// scoped with a 6h ceiling: a forgotten toggle cannot silently
/// eat a week of listening signals.
@MainActor
@Observable
final class PrivateSession {
    static let shared = PrivateSession()
    private static let untilKey = "themis.privateSessionUntil"

    var isOn: Bool {
        get { until > Date() }
        set {
            until = newValue ? Date().addingTimeInterval(6 * 3600) : .distantPast
            UserDefaults.standard.set(until.timeIntervalSince1970,
                                      forKey: Self.untilKey)
        }
    }
    private var until: Date = {
        let raw = UserDefaults.standard.double(forKey: PrivateSession.untilKey)
        return raw > 0 ? Date(timeIntervalSince1970: raw) : .distantPast
    }()

    /// Nonisolated read for API.markEvent (background session).
    nonisolated static var suppressesSignals: Bool {
        let raw = UserDefaults.standard.double(forKey: untilKey)
        return raw > Date().timeIntervalSince1970
    }
}

// MARK: - Hide song

/// Spotify pattern: hide a song so it stops surfacing. Distinct
/// from "Don't recommend" (a taste signal): hiding is local,
/// reversible from the same menu, and filters the queue, refill
/// and explicit lists -- the song simply is not there. Unhiding
/// restores it everywhere.
enum HiddenSongs {
    private static let key = "themis.hiddenSongs"

    static var ids: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }
    static func isHidden(_ track: Track) -> Bool {
        let all = ids
        return all.contains(track.id)
            || (track.videoId.map { all.contains($0) } ?? false)
    }
    static func setHidden(_ track: Track, _ hidden: Bool) {
        var all = ids
        if hidden {
            all.insert(track.id)
            if let vid = track.videoId { all.insert(vid) }
        } else {
            all.remove(track.id)
            if let vid = track.videoId { all.remove(vid) }
        }
        UserDefaults.standard.set(Array(all), forKey: key)
    }
    static func visible(_ tracks: [Track]) -> [Track] {
        let all = ids
        guard !all.isEmpty else { return tracks }
        return tracks.filter {
            !all.contains($0.id) && !all.contains($0.videoId ?? "")
        }
    }
}

// MARK: - Fuzzy search

/// Client fuzzy matching for Search: subsequence + edit distance,
/// so "temz" still surfaces "Tems" in suggestions and the
/// no-results state can offer a tappable "Did you mean".
enum FuzzySearch {
    static func normalize(_ s: String) -> String {
        s.lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
            .filter { $0.isLetter || $0.isNumber || $0 == " " }
            .trimmingCharacters(in: .whitespaces)
    }

    /// 0 = no match. Higher is closer.
    static func score(query: String, candidate: String) -> Int {
        let q = normalize(query), c = normalize(candidate)
        guard !q.isEmpty, !c.isEmpty else { return 0 }
        if c == q { return 100 }
        if c.hasPrefix(q) { return 90 }
        if c.contains(q) { return 80 }
        // Subsequence: every query letter in order.
        var qi = q.startIndex
        for ch in c where qi < q.endIndex {
            if ch == q[qi] { qi = q.index(after: qi) }
        }
        if qi == q.endIndex { return 60 }
        // Edit distance against the whole candidate and each word.
        let budget = q.count <= 4 ? 1 : 2
        var best = distance(q, c)
        for word in c.split(separator: " ") {
            best = min(best, distance(q, String(word)))
        }
        return best <= budget ? 50 - best * 10 : 0
    }

    static func ranked(query: String, candidates: [String],
                       limit: Int = 4) -> [String] {
        var seen = Set<String>()
        return candidates
            .map { ($0, score(query: query, candidate: $0)) }
            .filter { $0.1 > 0 && normalize($0.0) != normalize(query) }
            .sorted { $0.1 > $1.1 }
            .compactMap { seen.insert(normalize($0.0)).inserted ? $0.0 : nil }
            .prefix(limit)
            .map { $0 }
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if abs(a.count - b.count) > 3 { return 99 }
        var prev = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...max(b.count, 1) where !b.isEmpty {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1,
                             prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }
}

// MARK: - Release Radar / Daylist row

/// Home row, Spotify pattern: Release Radar (fresh songs from
/// artists you follow, smart-list backed when the server offers
/// one, chart-fresh fallback labelled honestly) + Daylist (the
/// mood queue for this part of the day, renamed as the day moves).
/// Client-only over existing endpoints; a failed load hides the
/// row, never blocks Home.
struct RadarDaylistRow: View {
    @State private var player = Player.shared
    @State private var radar: [Track] = []
    @State private var radarSub = "Fresh this week"
    @State private var busy: String?
    @State private var loaded = false

    private var daylist: (name: String, moodKey: String, sub: String) {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<11: return ("Daylist", "slow-morning", "soft morning start")
        case 11..<16: return ("Daylist", "locked-in", "midday focus")
        case 16..<21: return ("Daylist", "afrobeats-heat", "evening energy")
        default: return ("Daylist", "night-drive", "late night drive")
        }
    }

    var body: some View {
        Group {
            if loaded {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Made for today")
                        .font(.themis(22, weight: .bold))
                        .tracking(-0.8)
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, Theme.shelfMargin)
                    HStack(alignment: .top, spacing: Theme.shelfGap) {
                        card(key: "daily", title: "Release Radar",
                             sub: radarSub, busy: busy == "radar") {
                            playRadar()
                        }
                        card(key: daylist.moodKey, title: daylist.name,
                             sub: daylist.sub, busy: busy == "daylist") {
                            playDaylist()
                        }
                    }
                    .padding(.horizontal, Theme.shelfMargin)
                }
                .accessibilityIdentifier("home-radar-daylist-row")
            }
        }
        .task { await load() }
    }

    private func card(key: String, title: String, sub: String,
                      busy: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                GradientCover(key: key, title: title)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius,
                                                style: .continuous))
                    .overlay {
                        if busy { ProgressView().tint(.white) }
                    }
                Text(title)
                    .font(.themis(16, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(sub)
                    .font(.themis(13.5))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainHit())
    }

    private func load() async {
        guard !loaded else { return }
        // Server smart list wins when it exists (release radar /
        // daylist keys); otherwise followed-artist chart freshness.
        if let lists = try? await API.shared.smart(),
           let smart = lists.first(where: {
               $0.key.contains("release") || $0.key.contains("radar")
           }),
           let detail = try? await API.shared.smartPlaylist(key: smart.key),
           !detail.items.isEmpty {
            radar = HiddenSongs.visible(detail.items.filter { $0.isPlayable })
            radarSub = smart.sub ?? "New from artists you follow"
            loaded = !radar.isEmpty
            return
        }
        async let followsTask = try? API.shared.follows()
        async let trendingTask = try? API.shared.trending(limit: 30)
        let follows = await followsTask ?? []
        let pool = await trendingTask ?? []
        let followed = Set(follows.map { $0.name.lowercased() })
        var seen = Set<String>()
        let fresh = pool.compactMap { item -> Track? in
            guard !item.videoId.isEmpty, seen.insert(item.videoId).inserted
            else { return nil }
            return item.track
        }
        let mine = fresh.filter { followed.contains($0.artist.lowercased()) }
        radar = HiddenSongs.visible(mine.isEmpty ? Array(fresh.prefix(20)) : mine)
        radarSub = mine.isEmpty ? "Fresh this week"
                                : "New from artists you follow"
        loaded = !radar.isEmpty
    }

    private func playRadar() {
        guard busy == nil, !radar.isEmpty else { return }
        Haptics.light()
        player.play(radar, startAt: 0)
    }

    private func playDaylist() {
        guard busy == nil else { return }
        busy = "daylist"
        Task {
            defer { busy = nil }
            if let payload = try? await API.shared.mood(key: daylist.moodKey) {
                let tracks = HiddenSongs.visible(
                    payload.items.filter { $0.isPlayable })
                if tracks.isEmpty {
                    ToastCenter.shared.show("No songs for Daylist yet.")
                } else {
                    player.play(tracks, startAt: 0)
                }
            } else {
                ToastCenter.shared.show("Could not queue Daylist.")
            }
        }
    }
}

// MARK: - Diagnostics one-tap send

/// One tap: upload the counts-only diag snapshot now (the bundle190
/// endpoint, forced past its 6h throttle) and put the same summary
/// on the clipboard for a support message. No identifiers leave
/// the phone -- counters only, exactly like the background upload.
enum DiagnosticsSend {
    @MainActor
    static func send(completion: @escaping (Bool) -> Void) {
        UIPasteboard.general.string = PlaybackDiag.summary
        let build = Bundle.main.infoDictionary?["CFBundleVersion"]
            as? String ?? "?"
        API.shared.uploadPlaybackDiag(counters: PlaybackDiag.countersSnapshot,
                                      build: build) { ok in
            PlaybackDiag.bump(ok ? "diag-upload-ok" : "diag-upload-fail")
            DispatchQueue.main.async { completion(ok) }
        }
    }
}

/// Wrapping chip row (search "Did you mean", onboarding picks).
struct FlowChips: View {
    let items: [String]
    var action: (String) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8,
                                     alignment: .leading)],
                  alignment: .leading, spacing: 8) {
            ForEach(items, id: \.self) { item in
                Button { action(item) } label: {
                    Text(item)
                        .font(.themis(14, weight: .medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(Theme.surface, in: Capsule())
                }
                .buttonStyle(PlainHit())
            }
        }
    }
}

/// Translate / Meaning pills in a RESERVED row: layout space
/// between the lyrics viewport and the title, never an overlay
/// or safe-area inset over the words (ROCKMAN screenshot: the
/// bottom inset sat on the active lyric line).
struct LyricsPillRow: View {
    var wash: Color? = nil
    @State private var settings = LyricsSettings.shared
    var body: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            pill("Translate", icon: "character.bubble", on: settings.translateOn) {
                settings.translateOn.toggle()
            }
            pill("Meaning", icon: "text.book.closed", on: settings.meaningsOn) {
                settings.meaningsOn.toggle()
            }
        }
        .frame(height: 36)
        .accessibilityIdentifier("lyrics-pill-row")
    }
    private func pill(_ title: String, icon: String, on: Bool,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(title).font(.themis(11, weight: .bold))
            }
            .foregroundStyle(on ? Color.white : Color.white.opacity(0.65))
            .padding(.horizontal, 10)
            .frame(minHeight: 28)
            .background {
                if let wash { Capsule().fill(wash.opacity(on ? 0.38 : 0.18)) }
            }
            .overlay {
                if let wash { Capsule().stroke(wash.opacity(0.45), lineWidth: 1) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PlainHit())
        .accessibilityIdentifier("lyrics-\(title.lowercased())-pill")
        .accessibilityLabel("\(title) \(on ? "on" : "off")")
    }
}

/// Rediscover (and any smart list) empty-state fallback, client
/// only: an empty server list must never be a blank screen.
/// Liked songs first (Rediscover is your own taste coming back),
/// then the home feed, then trending. Hidden songs stay hidden.
enum SmartFallback {
    @MainActor
    static func songs() async -> [Track] {
        if let liked = try? await API.shared.likedTracks() {
            let out = HiddenSongs.visible(liked.filter { $0.isPlayable })
            if !out.isEmpty { return Array(Player.artistSpaced(out.shuffled()).prefix(30)) }
        }
        if let feed = try? await API.shared.feed(
            userId: Session.shared.userId, section: "home") {
            let out = HiddenSongs.visible(feed.filter { $0.isPlayable })
            if !out.isEmpty { return out }
        }
        if let trending = try? await API.shared.trending(limit: 30) {
            return HiddenSongs.visible(
                trending.filter { $0.isPlayable }.map { $0.track })
        }
        return []
    }
}
