import Foundation
import SwiftUI

/// Trending now: GET /trending?limit=20 ->
/// {items:[{video_id,title,artist,thumbnail,duration_s,rank,delta,
///           plays_24h,likes_24h}], generated_at}
/// (duration_ms / thumbnail_hd / album from the shared track
/// payload are accepted too -- see TrendingItem.)
///
/// One shared store feeds both surfaces (the Home row and the Discover
/// badge), so the chart is fetched once and the two can never disagree
/// about a rank. Best-effort throughout: if the endpoint is down or
/// empty, Home simply has no row and Discover has no badge -- trending
/// never breaks a screen that was already working.
struct TrendingItem: Identifiable, Decodable {
    let videoId: String
    let title: String
    let artist: String
    let thumbnail: String?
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

    var id: String { videoId }

    enum CodingKeys: String, CodingKey {
        case title, artist, thumbnail, album, rank, delta
        case videoId = "video_id"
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
        thumbnail = try c.decodeIfPresent(String.self, forKey: .thumbnail)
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

/// The one trending chart, shared by Home and Discover.
@MainActor
@Observable
final class TrendingStore {
    static let shared = TrendingStore()

    private(set) var items: [TrendingItem] = []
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
           Date().timeIntervalSince(last) < 300 {
            return
        }
        loading = true
        defer { loading = false }
        // Best-effort: a failed fetch keeps whatever chart is already
        // on screen (or none), never surfaces an error, and does not
        // stamp lastLoadAt -- so the next tab visit retries, which is
        // what lets the row appear once the endpoint lands. A
        // successful empty chart is a real answer and clears the row.
        guard let fetched = try? await API.shared.trending(limit: 20)
        else { return }
        items = fetched
        lastLoadAt = Date()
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
        .trackMenu(track)
        .onAppear { API.shared.warm(track) }
        .accessibilityIdentifier("home-trending-\(item.rank)")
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
