import Foundation
import SwiftUI

/// Home charts: GET /charts/home?limit=20 ->
/// {country, country_name,
///  themis:{title,items}, global:{title,items},
///  country_chart:{title,items}}
/// Items are TrendingItem-shaped: {title,artist,artwork,
/// video_id (nullable),rank,search_query?}. The older
/// GET /trending?limit=20 -> {items:[...]} is the fallback when
/// /charts/home is not up yet, so the THEMIS row never regresses.
/// (thumbnail / duration_ms / thumbnail_hd / album from the shared
/// track payload are accepted too -- see TrendingItem.)
///
/// One shared store feeds every surface (the three Home rows and the
/// Discover badge, which stays the THEMIS chart), so the charts are
/// fetched once and Home and Discover can never disagree about a
/// rank. Best-effort throughout: if an endpoint is down or a chart
/// is empty, that row simply does not show -- charts never break a
/// screen that was already working.
struct TrendingItem: Identifiable, Decodable {
    /// Nullable on the global/country charts: those entries may
    /// only carry a search_query, resolved by search on tap.
    let videoId: String
    let title: String
    let artist: String
    let thumbnail: String?
    /// What to search for when there is no video_id to play.
    let searchQuery: String?
    let thumbnailHD: String?
    let album: String?
    /// Catalogue length. The contract sends duration_s; the server's
    /// shared track payload sends duration_ms. Decode both, prefer
    /// duration_s, convert once in `track` -- nothing downstream ever
    /// measures a stream to learn the length.
    let durationS: Int?
    let durationMs: Int?
    /// var so API.trending can fill in position when a payload
    /// omits rank, instead of ever showing "#0".
    var rank: Int
    /// Rank movement since the previous chart: positive means the song
    /// climbed (e.g. +3 = up three places), negative means it fell.
    /// Absent/null for a new entry -- then no arrow is shown.
    let delta: Int?
    let plays24h: Int?
    let likes24h: Int?

    /// Chart entries without a video_id still need a stable,
    /// unique identity for ForEach -- rank+song, never "".
    var id: String {
        videoId.isEmpty ? "chart-\(rank)-\(artist)-\(title)" : videoId
    }

    enum CodingKeys: String, CodingKey {
        case title, artist, thumbnail, artwork, album, rank, delta
        case videoId = "video_id"
        case searchQuery = "search_query"
        case thumbnailHD = "thumbnail_hd"
        case durationS = "duration_s"
        case durationMs = "duration_ms"
        case plays24h = "plays_24h"
        case likes24h = "likes_24h"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoId = (try c.decodeIfPresent(String.self, forKey: .videoId)) ?? ""
        title = (try c.decodeIfPresent(String.self, forKey: .title)) ?? "Unknown"
        artist = ((try c.decodeIfPresent(String.self, forKey: .artist)) ?? "Unknown Artist")
            .replacingOccurrences(of: " - Topic", with: "")
        // /charts/home calls the cover `artwork`; /trending and the
        // shared track payload call it `thumbnail`. Accept both.
        let rawThumb = try c.decodeIfPresent(String.self, forKey: .thumbnail)
        let rawArtwork = try c.decodeIfPresent(String.self, forKey: .artwork)
        thumbnail = Self.absoluteArtwork(rawThumb ?? rawArtwork)
        searchQuery = try c.decodeIfPresent(String.self, forKey: .searchQuery)
        thumbnailHD = try c.decodeIfPresent(String.self, forKey: .thumbnailHD)
        album = try c.decodeIfPresent(String.self, forKey: .album)
        // duration_s is the catalogue length; delta/plays/likes are
        // chart furniture. All decode leniently (whole, fractional or
        // string numbers) so one odd field can never kill the row.
        durationS = c.decodeTrendingIntIfPresent(forKey: .durationS)
        durationMs = c.decodeTrendingIntIfPresent(forKey: .durationMs)
        rank = c.decodeTrendingIntIfPresent(forKey: .rank) ?? 0
        delta = c.decodeTrendingIntIfPresent(forKey: .delta)
        plays24h = c.decodeTrendingIntIfPresent(forKey: .plays24h)
        likes24h = c.decodeTrendingIntIfPresent(forKey: .likes24h)
    }

    /// Chart artwork may arrive as a server-relative path
    /// ("/artwork?..."); make it loadable. Absolute URLs pass
    /// through untouched.
    private static func absoluteArtwork(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw.hasPrefix("/") {
            return API.base.absoluteString + String(raw.dropFirst())
        }
        return raw
    }

    /// The playable row for this chart entry. The thumbnail rides along
    /// as the cover fallback; a YouTube frame still goes through the
    /// server's square /artwork crop via Track.artURL, so covers in the
    /// row are square like every other Home card.
    var track: Track {
        Track(id: videoId, videoId: videoId, title: title, artist: artist,
              album: album,
              durationMs: durationS.map { $0 * 1000 } ?? durationMs,
              thumbnail: thumbnail, thumbnailHD: thumbnailHD)
    }

    var isPlayable: Bool { !videoId.isEmpty }

    /// The search-play fallback query for an entry with no video_id.
    var fallbackQuery: String {
        if let q = searchQuery?.trimmingCharacters(in: .whitespacesAndNewlines),
           !q.isEmpty { return q }
        return "\(artist) \(title)"
    }
}

/// One chart of GET /charts/home: {title, items:[TrendingItem]}.
struct ChartSection: Decodable {
    let title: String?
    let items: [TrendingItem]

    enum CodingKeys: String, CodingKey { case title, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        items = (try c.decodeIfPresent([TrendingItem].self, forKey: .items)) ?? []
    }
}

/// GET /charts/home?limit=20. Every field is optional in practice:
/// a chart the server has nothing for arrives empty/absent and its
/// Home row hides.
struct ChartsHomePayload: Decodable {
    let country: String?
    let countryName: String?
    let themis: ChartSection?
    let global: ChartSection?
    let countryChart: ChartSection?

    enum CodingKeys: String, CodingKey {
        case country, themis, global
        case countryName = "country_name"
        case countryChart = "country_chart"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        country = try c.decodeIfPresent(String.self, forKey: .country)
        countryName = try c.decodeIfPresent(String.self, forKey: .countryName)
        themis = try c.decodeIfPresent(ChartSection.self, forKey: .themis)
        global = try c.decodeIfPresent(ChartSection.self, forKey: .global)
        countryChart = try c.decodeIfPresent(ChartSection.self, forKey: .countryChart)
    }
}

struct TrendingPayload: Decodable {
    let items: [TrendingItem]
    /// When the server built the chart. Display never depends on it,
    /// so it decodes leniently (ISO string or epoch number).
    let generatedAt: String?

    enum CodingKeys: String, CodingKey {
        case items
        case generatedAt = "generated_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try c.decodeIfPresent([TrendingItem].self, forKey: .items)) ?? []
        if let text = try? c.decodeIfPresent(String.self, forKey: .generatedAt) {
            generatedAt = text
        } else if let epoch = try? c.decodeIfPresent(Double.self, forKey: .generatedAt) {
            generatedAt = String(epoch)
        } else {
            generatedAt = nil
        }
    }
}

/// The Home charts, shared by Home and Discover. `items` is the
/// THEMIS chart -- the Discover badge reads it, so the badge stays
/// "Trending now on THEMIS" even though Home now shows three rows.
@MainActor
@Observable
final class TrendingStore {
    static let shared = TrendingStore()

    /// Trending now on THEMIS (last 24 hours). Discover badge chart.
    private(set) var items: [TrendingItem] = []
    /// Trending now, around the world.
    private(set) var globalItems: [TrendingItem] = []
    /// The country chart (e.g. "Top Nigeria hits").
    private(set) var countryItems: [TrendingItem] = []
    private(set) var countryTitle: String?
    private(set) var country: String?
    private(set) var countryName: String?
    private var lastLoadAt: Date?
    private var loading = false

    private init() {}

    /// Video ids arrive bare from some endpoints and prefixed
    /// ("ytm:"/"yt:") from others; match on the bare id either way,
    /// the same normalisation API.artURL already applies.
    nonisolated static func normalizedId(_ raw: String?) -> String? {
        guard var id = raw, !id.isEmpty else { return nil }
        for pre in ["ytm:", "yt:"] where id.hasPrefix(pre) {
            id = String(id.dropFirst(pre.count))
            break
        }
        return id.isEmpty ? nil : id
    }

    /// The chart rank of a track, if it is trending right now.
    func rank(for track: Track) -> Int? {
        guard let key = Self.normalizedId(track.videoId) ?? Self.normalizedId(track.id)
        else { return nil }
        return items.first { Self.normalizedId($0.videoId) == key }?.rank
    }

    /// Fetch when there is no chart yet or it is older than five
    /// minutes. `force` is pull-to-refresh on Home.
    func refresh(force: Bool = false) async {
        guard !loading else { return }
        if !force, let last = lastLoadAt,
           Date().timeIntervalSince(last) < 60 {
            return
        }
        loading = true
        defer { loading = false }
        // Best-effort: a failed fetch keeps whatever charts are
        // already on screen (or none), never surfaces an error, and
        // does not stamp lastLoadAt -- so the next tab visit retries,
        // which is what lets a row appear once its endpoint lands. A
        // successful empty chart is a real answer and clears its row.
        if let charts = try? await API.shared.chartsHome(limit: 20) {
            items = charts.themis
            globalItems = charts.global
            countryItems = charts.country
            countryTitle = charts.countryTitle
            country = charts.countryCode
            countryName = charts.countryName
            lastLoadAt = Date()
            return
        }
        // /charts/home not up yet (or down): the old single chart
        // still fills the THEMIS row and the Discover badge.
        guard let fetched = try? await API.shared.trending(limit: 20)
        else { return }
        items = fetched
        lastLoadAt = Date()
    }

    /// Drop the cached stamp so the next refresh really refetches --
    /// used after the country override changes in Settings, so Home
    /// picks up the new country chart on its next visit.
    func invalidate() {
        lastLoadAt = nil
    }
}

/// The white "Trending now #n" badge. White accent on black text, no
/// border -- the same treatment as the inbox badge.
struct TrendingBadge: View {
    let rank: Int

    var body: some View {
        Text("Trending now #\(rank)")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(Color.black)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.white))
            .accessibilityIdentifier("discover-trending-badge")
            .accessibilityLabel("Trending now, number \(rank)")
    }
}

/// One card in the Home "Trending now" row: square cover, white rank
/// badge, delta arrow when the server sent one, title and artist
/// underneath -- the TrackCard shape, with the chart furniture on top.
struct TrendingCard: View {
    let item: TrendingItem
    var width: CGFloat = 148
    /// Which Home row this card sits in, for UI tests:
    /// "home-trending" (THEMIS), "home-global", "home-country".
    var identifierPrefix: String = "home-trending"
    /// True while a no-video_id entry is being search-resolved, so
    /// the tap visibly did something.
    var resolving: Bool = false
    var onPlay: () -> Void

    /// "↑3" / "↓2" when the song moved; "—" when it held its place;
    /// nothing at all for a new entry (delta absent).
    private var deltaText: String? {
        guard let delta = item.delta else { return nil }
        if delta > 0 { return "↑\(delta)" }
        if delta < 0 { return "↓\(abs(delta))" }
        return "—"
    }

    private var deltaLabel: String? {
        guard let delta = item.delta else { return nil }
        if delta > 0 { return "up \(delta)" }
        if delta < 0 { return "down \(abs(delta))" }
        return "unchanged"
    }

    var body: some View {
        let track = item.track
        Button(action: onPlay) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    Artwork(url: track.artURL(size: 640), fallbacks: track.artFallbacks)
                        .frame(width: width, height: width)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    HStack(alignment: .top) {
                        Text("#\(item.rank)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.white))
                        Spacer()
                        if let deltaText {
                            Text(deltaText)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color.black.opacity(0.55)))
                        }
                    }
                    .padding(8)
                    if resolving {
                        ZStack {
                            Color.black.opacity(0.45)
                            ProgressView()
                                .tint(Color.white)
                        }
                        .frame(width: width, height: width)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
                Text(track.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainHit())
        // The long-press menu acts on a video_id (like/download/
        // queue); an unresolved chart entry has none yet, so it
        // gets no menu rather than a menu of dead actions.
        .modifier(ChartTrackMenu(track: track, enabled: item.isPlayable))
        .onAppear { if item.isPlayable { API.shared.warm(track) } }
        .accessibilityIdentifier("\(identifierPrefix)-\(item.rank)")
        .accessibilityLabel(
            "Trending number \(item.rank)"
            + (deltaLabel.map { ", \($0)" } ?? "")
            + ": \(track.title) by \(track.artist)")
    }
}

private extension KeyedDecodingContainer {
    /// Int, Double or numeric String ("+3" included), else nil.
    func decodeTrendingIntIfPresent(forKey key: Key) -> Int? {
        // try? flattens decodeIfPresent's optional, so a missing/null
        // value and a type mismatch both land in the next branch.
        if let whole = try? decodeIfPresent(Int.self, forKey: key) { return whole }
        if let frac = try? decodeIfPresent(Double.self, forKey: key) {
            return Int(frac.rounded())
        }
        if let text = try? decodeIfPresent(String.self, forKey: key) {
            return Int(text)
        }
        return nil
    }
}

/// trackMenu, only for entries that already carry a video_id.
private struct ChartTrackMenu: ViewModifier {
    let track: Track
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            content.trackMenu(track)
        } else {
            content
        }
    }
}

/// The three Home charts after cleaning (deduped, ranks filled),
/// as TrendingStore holds them.
struct ChartsHome {
    var themis: [TrendingItem] = []
    var global: [TrendingItem] = []
    var country: [TrendingItem] = []
    var countryTitle: String?
    var countryCode: String?
    var countryName: String?
}
