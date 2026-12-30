import WidgetKit
import SwiftUI
import UIKit

struct NowPlayingEntry: TimelineEntry {
    let date: Date
    let snapshot: NowPlayingSnapshot?
    let artwork: UIImage?
}

struct NowPlayingProvider: TimelineProvider {
    func placeholder(in context: Context) -> NowPlayingEntry {
        NowPlayingEntry(date: Date(),
                        snapshot: NowPlayingSnapshot(title: "Nothing playing",
                                                     artist: "THEMIS",
                                                     album: nil,
                                                     isPlaying: false,
                                                     position: 0,
                                                     duration: 0,
                                                     updatedAt: Date()),
                        artwork: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (NowPlayingEntry) -> Void) {
        // Build 83 logic, restored in 103: complete IMMEDIATELY with
        // the local entry. Build 102 waited on a server fetch here
        // (and in getTimeline) when the keychain snapshot was
        // missing; on the phone that left the gallery / placed
        // widget on "Nothing playing" / the placeholder instead of
        // the last track. The server is a background refresh only.
        Task { completion(await liveEntry(deadline: 4)) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        // Root cause build104: sideload re-sign strips App Group +
        // keychain sharing, and GET /nowplaying required auth the
        // widget cannot present (401). Server is now device-keyed
        // (identifierForVendor is the unguessable key, POST stays
        // authed). Wait for it BEFORE completing -- a background
        // Task after completion() is killed when the extension
        // suspends, which is why 103/104 stayed "Nothing playing".
        // Deadline-bounded so 3G cannot stall the timeline; local
        // snapshot is the fallback, never the only source.
        Task {
            let current = await liveEntry(deadline: 5)
            let refresh: Date
            if let snap = current.snapshot, snap.isPlaying, snap.duration > 5 {
                // Cap at 3 min: a fetch that raced the app's report
                // (previous track) must self-heal fast, not freeze
                // until that track would have ended.
                refresh = Date().addingTimeInterval(min(180, max(30, snap.duration - snap.estimatedPosition)))
            } else {
                refresh = Date().addingTimeInterval(300)
            }
            completion(Timeline(entries: [current], policy: .after(refresh)))
        }
    }

    private func liveEntry(deadline: Double) async -> NowPlayingEntry {
        if let server = await withDeadline(deadline, { await self.serverEntry() }),
           let snap = server.snapshot {
            // Cache the server truth locally (build109 dropped this):
            // when a later fetch fails/times out, entry() served the
            // pre-change snapshot -- stale track on the Home Screen.
            let cached = NowPlayingSnapshot.load()
            let sameTrack = cached?.title == snap.title && cached?.videoId == snap.videoId
            NowPlayingSnapshot.save(snap)
            var art = server.artwork?.resized(to: 240)
            if let art, let data = art.jpegData(compressionQuality: 0.7) {
                ThemisKeychain.saveArtwork(data)
            } else if sameTrack, let data = ThemisKeychain.loadArtwork() {
                // Keychain art only ever for the SAME track: pairing
                // a new title with the previous cover is the artwork
                // fallback/wrong-art regression.
                art = UIImage(data: data)?.resized(to: 240)
            } else {
                ThemisKeychain.clearArtwork()
            }
            return NowPlayingEntry(date: Date(), snapshot: Self.normalized(snap),
                                   artwork: art)
        }
        return entry()
    }

    private func withDeadline<T>(_ seconds: Double, _ work: @escaping () async -> T?) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await work() }
            group.addTask { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// Build an entry from a keychain snapshot. Keychain-ONLY: the
    /// cover the app wrote into the keychain with the snapshot, local
    /// and instant, no network. The old server /artwork fallback here
    /// stalled getTimeline on 3G and left the widget a white
    /// placeholder; the App Group file is the only other local source.
    private func keychainEntry(snapshot: NowPlayingSnapshot) -> NowPlayingEntry {
        var image: UIImage?
        if let data = ThemisKeychain.loadArtwork(), let img = UIImage(data: data) {
            image = img
        }
        if image == nil, let url = ThemisGroup.artworkURL {
            image = UIImage(contentsOfFile: url.path)
        }
        // Downscale for the extension's tight memory budget; the
        // widget shows at most ~170pt of art.
        return NowPlayingEntry(date: Date(), snapshot: Self.normalized(snapshot),
                               artwork: image?.resized(to: 240))
    }

    /// A snapshot that says "playing" long after the track must have
    /// ended (app killed mid-song, optimistic flip never drained) is
    /// stale: render it paused at the end instead of showing a pause
    /// glyph and a full scrubber forever. Title/art stay, so the
    /// resume tap still makes sense.
    static func normalized(_ snap: NowPlayingSnapshot) -> NowPlayingSnapshot {
        guard snap.isPlaying, snap.duration > 5 else { return snap }
        let endsAt = snap.updatedAt.addingTimeInterval(max(0, snap.duration - snap.position))
        guard Date() > endsAt.addingTimeInterval(120) else { return snap }
        var stale = snap
        stale.isPlaying = false
        stale.position = snap.duration
        return stale
    }

    /// Fetch the now-playing state the app reported to the server.
    /// Returns nil when the server has nothing (or the fetch fails),
    /// so the caller falls back to the App Group snapshot.
    private func serverEntry() async -> NowPlayingEntry? {
        guard let deviceId = UIDevice.current.identifierForVendor?.uuidString,
              let url = URL(string: "\(ThemisServer.baseURL.absoluteString)/nowplaying?device=\(deviceId)") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3
        req.cachePolicy = .reloadIgnoringLocalCacheData
        // A paused last track is still the widget's track: accept any
        // non-empty title. Requiring playing==true discarded the
        // paused report (the app posts is_playing:false on pause and
        // title:"" on clear), leaving "Nothing playing" forever after
        // a pause/kill. is_playing defaults false, not true.
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let title = json["title"] as? String, !title.isEmpty else { return nil }
        let snapshot = NowPlayingSnapshot(
            title: title,
            artist: json["artist"] as? String ?? "",
            album: json["album"] as? String,
            isPlaying: json["is_playing"] as? Bool ?? false,
            position: (json["position"] as? Double) ?? 0,
            duration: (json["duration"] as? Double) ?? 0,
            updatedAt: (json["updated_at"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date(),
            videoId: (json["video_id"] as? String).flatMap { $0.isEmpty ? nil : $0 })
        var image: UIImage?
        if let b64 = json["artwork_b64"] as? String,
           let data = Data(base64Encoded: b64),
           let img = UIImage(data: data) { image = img }
        if image == nil {
            // Bounded URL fallback (build107 removed it entirely, so
            // any report without embedded art -- the normal track-
            // change race -- rendered the placeholder). Two
            // candidates max, 2s each, inside the liveEntry deadline:
            // the THEMIS /artwork URL the app reported, then the
            // YouTube CDN frame for the same video id.
            var candidates: [URL] = []
            if let artStr = json["artwork"] as? String, let u = URL(string: artStr) {
                candidates.append(u)
            }
            if let vid = snapshot.videoId,
               let u = URL(string: "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg") {
                candidates.append(u)
            }
            for candidate in candidates.prefix(2) {
                var artReq = URLRequest(url: candidate)
                artReq.timeoutInterval = 2
                guard let (imgData, resp) = try? await URLSession.shared.data(for: artReq),
                      (resp as? HTTPURLResponse)?.statusCode == 200,
                      let img = UIImage(data: imgData) else { continue }
                image = img
                break
            }
        }
        return NowPlayingEntry(date: Date(), snapshot: snapshot, artwork: image)
    }

    private func entry() -> NowPlayingEntry {
        // Same sources as keychainEntry: getSnapshot (widget gallery)
        // used to skip the keychain cover, so the gallery preview and
        // any no-snapshot entry showed blank art.
        if let snap = NowPlayingSnapshot.load() {
            return keychainEntry(snapshot: snap)
        }
        return NowPlayingEntry(date: Date(), snapshot: nil, artwork: nil)
    }
}

extension Image {
    /// Keep the cover in colour under tinted / clear Home Screen styles
    /// (iOS 18+). Without it the opaque JPEG becomes a white rectangle.
    /// widgetAccentedRenderingMode is an Image modifier that returns
    /// some View, so this goes between resizable() and scaledToFill().
    func keepFullColor() -> some View {
        if #available(iOS 18.0, *) { return self.widgetAccentedRenderingMode(.fullColor) }
        return self
    }
}

/// Square THEMIS logo badge = the app-icon tile, full slot.
/// Build215 audit: every canonical mark is the SAME asset --
/// AppIcon icon-1024, LaunchLogo imageset, playthemis.xyz
/// header logo and web themis-logo.png all carry the identical
/// two-wave mark (viewed side by side). Excel still said the
/// 214 lockscreen badge "isnt Themis logo": 213/214 stretched
/// that mark to 88% of the slot inside a white ring on a
/// translucent square, so at slot size it read as a generic
/// infinity symbol, not the THEMIS icon he knows. Fix is
/// presentation, not a different asset: replicate the app
/// icon exactly -- black rounded square filling the slot,
/// mark at icon proportion (measured icon-1024: mark spans
/// 68% of tile width, centred), no ring.
/// Accessory widgets render vibrant (colour discarded, alpha
/// kept, one tint), so the tile is black at alpha 0.58 behind
/// the solid template mark (alpha 1): alpha contrast keeps
/// tile and mark separate in vibrant mode, and in full colour
/// it reads as the black THEMIS icon tile on any wallpaper.
/// Image("LaunchLogo") resolves from the app asset catalog
/// compiled into the appex (project.yml, build213).
struct ThemisLogoBadge: View {
    // Build216: exact themis-logo-512 pixels embedded (thick
    // two-wave mark Excel pointed at), alpha-contrast derived
    // pixel-for-pixel (tile 0.45 / wave 1.0) so vibrant
    // lockscreen rendering keeps the wave visible. No ring,
    // no inset, no redrawn/vector shape, full slot square.
    private static let logo: UIImage? = {
        let b64 =
        "iVBORw0KGgoAAAANSUhEUgAAAgAAAAIACAYAAAD0eNT6AABKXklEQVR4nO3d6ZdkZZX4+29m1sxYxVglAgIqNooCDvwAFRzbAbUd" +
        "W9tZu9Xue1/5f9y17lr3Xu12bId2QLulBRVtFW2wUUbBAZRZ5qGAAmrOzPtix/6dJ6MiqzIz4pwYzvezVqysihwiMuLks/cz7Wdq" +
        "fn7+00iSpFaZHvYTkCRJzTMBkCSphUwAJElqIRMASZJayARAkqQWMgGQJKmFTAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJaiET" +
        "AEmSWsgEQJKkFjIBkCSphUwAJElqIRMASZJayARAkqQWMgGQJKmFTAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJaiETAEmSWsgE" +
        "QJKkFjIBkCSphUwAJElqIRMASZJayARAkqQWMgGQJKmFTAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJaiETAEmSWsgEQJKkFjIB" +
        "kCSphUwAJElqIRMASZJayARAkqQWMgGQJKmFTAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJaiETAEmSWsgEQJKkFjIBkCSphUwA" +
        "JElqIRMASZJayARAkqQWMgGQJKmFTAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJaiETAEmSWsgEQJKkFjIBkCSphUwAJElqIRMA" +
        "SZJayARAkqQWMgGQJKmFTAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJaiETAEmSWsgEQJKkFjIBkCSphUwAJElqIRMASZJayARA" +
        "kqQWMgGQJKmFTAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJaiETAEmSWsgEQJKkFjIBkCSphUwAJElqIRMASZJayARAkqQWMgGQ" +
        "JKmFTAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJaiETAEmSWsgEQJKkFjIBkCSphUwAJElqIRMASZJayARAkqQWMgGQJKmFTAAk" +
        "SWohEwBJklrIBECSpBYyAZAkqYVMACRJaiETAEmSWsgEQJKkFjIBkCSphUwAJElqIRMASZJayARAkqQWMgGQJKmFVg37CUjLMLXI" +
        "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" +
        "7ueWtxzaz/K8W4G7iR7+HcBDXT/T3r4GxgRA0iTqDpq5FuCBzu0KYuj9GOAkohd+ErGoMBOB5T5OPlYvvY453k3s1b+BWMx3OxHw" +
        "93Z9bZ6HYNU+DZQJgKRJ16v3PU/srb+7c4PojR8KbCK2Fh5F1Bo4mlh9v55oMzMgT7PvFsNcgJcJxx5imH8rsUbh8c6/8/Yk+/bk" +
        "y+doT1+1MQGQ1Cbdvegy2M4SC+0e6/qeKWKOfg2xYj/bzXWdW7knfzuRWEwRwX8H0aPfvZ/n1B3w7emrESYAktqsV7At5/zz87lI" +
        "8Kk+HqsM9HR9NOCrcSYAkrTQ/gLycncHzHf920CvkWECIElLZwDXxJiEGtmSJGmZTAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJ" +
        "aiETAEmSWsgEQJKkFjIBkCSphUwAJElqIRMASZJayARAkqQWMgGQJKmFTAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJaiETAEmS" +
        "WsgEQJKkFjIBkCSphUwAJElqIRMASZJayARAkqQWMgGQJKmFTAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJaiETAEmSWsgEQJKk" +
        "FjIBkCSphUwAJElqIRMASZJayARAkqQWMgGQJKmFTAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJaiETAEmSWsgEQJKkFjIBkCSp" +
        "hUwAJElqIRMASZJayARAkqQWMgGQJKmFTAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJaiETAEmSWsgEQJKkFjIBkCSphUwAJElq" +
        "IRMASZJayARAkqQWMgGQJKmFTAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJaiETAEmSWsgEQJKkFjIBkCSphUwAJElqIRMASZJa" +
        "yARAkqQWMgGQJKmFTAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJaiETAEmSWsgEQJKkFjIBkCSphUwAJElqIRMASZJayARAkqQW" +
        "MgGQJKmFTAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJaiETAEmSWsgEQJKkFjIBkCSphUwAJElqIRMASZJayARAkqQWMgGQJKmF" +
        "TAAkSWohEwBJklrIBECSpBYyAZAkqYVMACRJaiETAEmSWsgEQJKkFjIBkCSphUwAJElqIRMASZJayARAkqQWMgGQJKmFTAAkSWoh" +
        "EwBJklrIBECSpBYyAZAkqYVMACRJaqH/H4n7+xw9bZLSAAAAAElFTkSuQmCC"
        return Data(base64Encoded: b64).flatMap { UIImage(data: $0) }
    }()

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            Group {
                if let logo = Self.logo {
                    Image(uiImage: logo)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color.black.opacity(0.58)
                }
            }
            .frame(width: side, height: side)
            .clipped()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

struct NowPlayingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: NowPlayingEntry

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            case .accessoryInline: inline
            case .systemMedium: medium
            default: small
            }
        }
        .containerBackground(for: .widget) {
            // Build211: no AccessoryWidgetBackground behind the
            // circular badge -- it draws the solid blue-tinted
            // circle Excel saw and swallows the square. Clear, so
            // the alpha-contrast square badge is the whole widget.
            // Rectangular/inline keep the standard accessory
            // background; home families keep the dark fill.
            if family == .accessoryCircular {
                Color.clear
            } else if family == .accessoryRectangular || family == .accessoryInline {
                AccessoryWidgetBackground()
            } else {
                Color(red: 0.05, green: 0.05, blue: 0.06)
            }
        }
    }

    // MARK: - Home screen

// Disc card (Pinterest ref): artwork as a vinyl disc cropped by
    // the top edge, centre hole, waveform, artist, title, progress,
    // time, prev/play/next. Widgets cannot animate the disc sliding
    // down, so it rests in the landed position.
    private var disc: some View {
        ZStack {
            Circle().fill(Color.black)
            artwork.clipShape(Circle())
            Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
            Circle().fill(Color(red: 0.05, green: 0.05, blue: 0.06))
                .frame(width: 34, height: 34)
            Circle().fill(Color.gray.opacity(0.5))
                .frame(width: 10, height: 10)
        }
        .shadow(color: .black.opacity(0.25), radius: 10, y: 6)
    }

    /// Live progress: while playing, a timer-interval ProgressView
    /// animates on its own between timeline entries (no reloads);
    /// paused, the static capsule at the snapshot position.
    @ViewBuilder private var progressBar: some View {
        if let interval = playInterval {
            // labelsHidden: the timer ProgressView otherwise renders
            // its own elapsed label under the bar (duplicate time,
            // overlapping the title in the small widget -- build 102
            // gallery shot).
            ProgressView(timerInterval: interval, countsDown: false)
                .progressViewStyle(.linear)
                .tint(.white)
                .labelsHidden()
                .frame(height: 4)
                .clipped()
        } else {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18))
                    Capsule().fill(Color.white)
                        .frame(width: geo.size.width * progressFraction)
                }
            }
            .frame(height: 3)
        }
    }

    /// Wall-clock interval the current track occupies, for the timer
    /// progress bar / counting time label. Nil when paused or the
    /// duration is unknown.
    private var playInterval: ClosedRange<Date>? {
        guard let snap = entry.snapshot, snap.isPlaying, snap.duration > 5 else { return nil }
        let start = snap.updatedAt.addingTimeInterval(-snap.position)
        return start...start.addingTimeInterval(snap.duration)
    }

    private var progressFraction: CGFloat {
        guard let snap = entry.snapshot, snap.duration > 5 else { return 0 }
        return min(1, max(0, CGFloat(snap.estimatedPosition(at: entry.date) / snap.duration)))
    }

    /// "0:42 / 3:12" -- the elapsed side counts up live while playing.
    @ViewBuilder private var timeRow: some View {
        if let snap = entry.snapshot, snap.duration > 5 {
            HStack(spacing: 4) {
                if let interval = playInterval {
                    Text(timerInterval: interval, countsDown: false)
                } else {
                    Text(timeLabel(snap.estimatedPosition(at: entry.date)))
                }
                Text("/ \(timeLabel(snap.duration))")
            }
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func timeLabel(_ sec: Double) -> String {
        let t = max(0, Int(sec))
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    // Build 111: AudioPlaybackIntent buttons. Root cause of "every
    // tap opens the app" was these being themis:// Links (and the
    // intents' openAppWhenRun). iOS now runs perform() in the app
    // process in the background and drives Player directly; the
    // system reloads this timeline when perform() returns, and
    // Player publishes the new snapshot. Tap frames stay 44pt.
    /// Build209 (Excel): home widget heart removed, Previous
    /// restored -- prev/play/next on small AND medium. The heart
    /// stays in the miniplayer (app) and on the lockscreen
    /// rectangular widget; only the home widget loses it.
    private var controls: some View {
        HStack(spacing: 14) {
            Button(intent: PreviousTrackIntent()) {
                Image(systemName: "backward.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            Button(intent: TogglePlayIntent()) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            Button(intent: NextTrackIntent()) {
                Image(systemName: "forward.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
    }

    private var small: some View {
        VStack(spacing: 6) {
            filledArtwork.frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(title).font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white).lineLimit(1)
            Text(artist).font(.system(size: 11))
                .foregroundStyle(.gray).lineLimit(1)
            controls
        }
        .padding(10)
        .widgetURL(URL(string: "themis://nowplaying"))
    }

    private var medium: some View {
        HStack(spacing: 14) {
            filledArtwork.frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white).lineLimit(2)
                Text(artist).font(.system(size: 12))
                    .foregroundStyle(.gray).lineLimit(1)
                controls
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .widgetURL(URL(string: "themis://nowplaying"))
    }

    // MARK: - Lock screen

    /// Build209 (Excel, Spotify ref): circular THEMIS logo badge,
    /// not square artwork with a play glyph. Tap still toggles
    /// play/pause in place.
    private var circular: some View {
        // Build213: full slot, Spotify-size square (was 44pt).
        Button(intent: TogglePlayIntent()) {
            ThemisLogoBadge()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.plain)
    }

    private var rectangular: some View {
        HStack(spacing: 8) {
            ThemisLogoBadge()
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(artist)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            // Bundle203: lockscreen heart beside play.
            Button(intent: ToggleLikeIntent()) {
                Image(systemName: (entry.snapshot?.isLiked ?? false)
                      ? "heart.fill" : "heart")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            Button(intent: TogglePlayIntent()) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        // Margins are disabled for the circular full-slot badge;
        // keep the rectangular row off the edges (Resume shape).
        .padding(.horizontal, 12)
        .widgetURL(URL(string: "themis://nowplaying"))
    }

    private var inline: some View {
        Label("\(title) — \(artist)", systemImage: isPlaying ? "waveform" : "pause.fill")
            .padding(.horizontal, 4)
            .widgetURL(URL(string: "themis://nowplaying"))
    }

    // MARK: - Pieces

    /// Play / pause in place via TogglePlayIntent (build 83
    /// transport, see controls).
    private var playButton: some View {
        Button(intent: TogglePlayIntent()) {
            playGlyph(size: 18, box: 44)
        }
        .buttonStyle(.plain)
    }

    /// Tinted / clear Home Screen styles (iOS 18+/26) re-colour every
    /// widget to one accent: a black glyph on a white circle turns into
    /// a plain white circle. Use an outline ring there so the glyph
    /// stays visible.
    @ViewBuilder private func playGlyph(size: CGFloat, box: CGFloat) -> some View {
        let name = isPlaying ? "pause.fill" : "play.fill"
        if renderingMode == .fullColor {
            Image(systemName: name)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: box, height: box)
                .background(.white, in: Circle())
        } else {
            Image(systemName: name)
                .font(.system(size: size, weight: .semibold))
                .widgetAccentable()
                .frame(width: box, height: box)
                .overlay(Circle().strokeBorder(.primary, lineWidth: 1.5))
        }
    }

    private var placeholderFill: Color {
        renderingMode == .fullColor ? Color(red: 0.11, green: 0.11, blue: 0.13)
                                    : Color.white.opacity(0.14)
    }

    @ViewBuilder private var artwork: some View {
        if let image = entry.artwork {
            Image(uiImage: image).resizable().keepFullColor().scaledToFill()
        } else {
            placeholderFill
        }
    }

    /// A square, filled cover that also has a placeholder note, for the small
    /// shapes where the art is not merely a background.
    private var filledArtwork: some View {
        ZStack {
            placeholderFill
            if let image = entry.artwork {
                Image(uiImage: image).resizable().keepFullColor().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 28))
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
    }

    private var artworkBackground: some View {
        ZStack {
            Color(red: 0x12 / 255, green: 0x12 / 255, blue: 0x12 / 255)
            artwork
        }
    }

    private var title: String { entry.snapshot?.title ?? "Nothing playing" }
    private var artist: String { entry.snapshot?.artist ?? "Open THEMIS" }
    private var isPlaying: Bool { entry.snapshot?.isPlaying ?? false }
}

struct THEMISNowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "THEMISNowPlaying", provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
        }
        .configurationDisplayName("Now Playing")
        .description("What THEMIS is playing, on the Home Screen and the Lock Screen.")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
        // Lane D: build213 filled the slot in the view but left
        // the system's default content margins on THIS widget
        // (Resume already disabled them), so the circular badge
        // still rendered shrunk inside its slot -- smaller than
        // Spotify's. Disabled: the square badge IS the slot.
        // Small/medium/rectangular carry their own padding.
        .contentMarginsDisabled()
    }
}

/// Tap-to-resume lockscreen widget: just the THEMIS logo. Tapping it
/// plays the last track (ResumeLastIntent -> the app resumes, or
/// restores the last played song when nothing is loaded).
/// Spotify's lock screen shows just the Spotify logo as its art; this
/// is the same idea in THEMIS's own black-and-white identity -- the
/// waveform mark, no cover, no text. The home widget is untouched;
/// the Live Activity was removed in 1.17dg, this widget is separate.
struct THEMISResumeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "THEMISResume", provider: NowPlayingProvider()) { entry in
            THEMISResumeWidgetView(entry: entry)
        }
        .configurationDisplayName("THEMIS Resume")
        .description("Tap the THEMIS logo on the Lock Screen to play the last track.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}

struct THEMISResumeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NowPlayingEntry

    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular: rectangular
            default: circular
            }
        }
        .containerBackground(for: .widget) {
            // Build211: circular gets clear (see NowPlaying) so the
            // square badge shows instead of the tinted circle;
            // rectangular keeps the standard accessory background.
            if family == .accessoryRectangular {
                AccessoryWidgetBackground()
            } else {
                Color.clear
            }
        }
    }

    /// Circular: just the logo badge, nothing else.
    private var circular: some View {
        // Build213: full slot, Spotify-size square (was 44pt).
        Button(intent: ResumeLastIntent()) {
            ThemisLogoBadge()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.plain)
    }

    /// Rectangular: logo + THEMIS + the last track, tap anywhere to resume.
    private var rectangular: some View {
        Button(intent: ResumeLastIntent()) {
            HStack(spacing: 10) {
                ThemisLogoBadge()
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text("THEMIS")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(entry.snapshot?.title ?? "Tap to play")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "play.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
            }
            // Margins are disabled for the circular full-slot
            // badge; keep the rectangular row off the edges.
            .padding(.horizontal, 12)
        }
        .buttonStyle(.plain)
    }
}

@main
struct THEMISWidgets: WidgetBundle {
    var body: some Widget {
        THEMISNowPlayingWidget()
        THEMISResumeWidget()
    }
}
