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
/// Build222: THEMIS wave as vector Shape. Contour traced
/// mechanically from LaunchLogo alpha (480x378 crop, 107 pts,
/// overlay-checked vs source pixels) -- exact mark, not redrawn.
/// Raster template image rendered as faint square in vibrant
/// accessory mode (build221 phone proof); vector shapes are
/// what Musializer/Harmony accessory widgets use and vibrant
/// rendering keeps shape alpha.
struct ThemisWaveShape: Shape {
    private static let pts: [(CGFloat, CGFloat)] = [
        (0.0021,0.2063), (0.0625,0.1190), (0.1229,0.0582), (0.1729,0.0238), (0.2437,0.0000), (0.3146,0.0053),
        (0.3646,0.0265), (0.4000,0.0503), (0.4542,0.1005), (0.5125,0.1746), (0.5479,0.2302), (0.6208,0.3122),
        (0.6771,0.2857), (0.7229,0.2778), (0.7896,0.2857), (0.8458,0.3122), (0.8833,0.2751), (0.9458,0.1878),
        (0.9604,0.1799), (0.9812,0.1825), (0.9938,0.1958), (1.0000,0.2143), (0.9938,0.2487), (0.9396,0.3228),
        (0.9021,0.3624), (0.9563,0.4206), (0.9979,0.4815), (1.0000,0.5079), (0.9875,0.5344), (0.9750,0.5423),
        (0.9583,0.5423), (0.9458,0.5344), (0.8854,0.4497), (0.8458,0.4101), (0.7979,0.4339), (0.7562,0.4444),
        (0.6854,0.4392), (0.6208,0.4101), (0.5813,0.4497), (0.5271,0.5265), (0.5167,0.5185), (0.5229,0.5317),
        (0.4771,0.5952), (0.4354,0.6402), (0.4562,0.6587), (0.5979,0.8466), (0.6438,0.8862), (0.7042,0.9153),
        (0.7646,0.9153), (0.8271,0.8836), (0.8812,0.8333), (0.9542,0.7381), (0.9708,0.7354), (0.9875,0.7434),
        (1.0000,0.7698), (0.9979,0.7937), (0.9625,0.8492), (0.8896,0.9312), (0.8271,0.9762), (0.7583,1.0000),
        (0.7083,1.0000), (0.6687,0.9894), (0.5958,0.9471), (0.5229,0.8730), (0.4521,0.7698), (0.3792,0.6878),
        (0.3229,0.7143), (0.2833,0.7222), (0.2292,0.7196), (0.1542,0.6878), (0.1167,0.7249), (0.0542,0.8122),
        (0.0396,0.8201), (0.0187,0.8175), (0.0063,0.8042), (0.0000,0.7857), (0.0063,0.7513), (0.0563,0.6825),
        (0.0979,0.6376), (0.0563,0.5952), (0.0021,0.5185), (0.0021,0.4815), (0.0167,0.4630), (0.0396,0.4577),
        (0.0563,0.4683), (0.1146,0.5503), (0.1542,0.5899), (0.1896,0.5714), (0.2479,0.5556), (0.3125,0.5608),
        (0.3792,0.5899), (0.4146,0.5556), (0.4604,0.4974), (0.5104,0.4206), (0.5646,0.3598), (0.5437,0.3413),
        (0.4042,0.1561), (0.3563,0.1138), (0.2938,0.0847), (0.2375,0.0847), (0.1771,0.1138), (0.1167,0.1693),
        (0.0458,0.2619), (0.0292,0.2646), (0.0125,0.2566), (0.0000,0.2302), (0.0021,0.2063),
    ]
    func path(in rect: CGRect) -> Path {
        var p = Path()
        // Mark aspect 480:378 inside rect, centred.
        let w = rect.width, h = w * 378.0 / 480.0
        let ox = rect.minX, oy = rect.minY + (rect.height - h) / 2
        for (i, pt) in Self.pts.enumerated() {
            let c = CGPoint(x: ox + pt.0 * w, y: oy + pt.1 * h)
            if i == 0 { p.move(to: c) } else { p.addLine(to: c) }
        }
        p.closeSubpath()
        return p
    }
}

struct ThemisLogoBadge: View {
    // Build218: exact themis-logo-512 pixels embedded opaque
    // (black tile, white thick two-wave). Build216's all-white
    // alpha-contrast image rendered as a blank translucent
    // square on Excel's lock screen: vibrant flattening kept
    // the tile alpha and swallowed the wave. Fix: opaque exact
    // logo + widgetAccentedRenderingMode(.fullColor) via
    // keepFullColor(), same as lockscreen artwork, so the
    // black square + white wave show exactly. No ring, no
    // inset, no redrawn/vector shape, full slot square.
    private static let logo: UIImage? = {
        let b64 =
        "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"
        return Data(base64Encoded: b64).flatMap { UIImage(data: $0) }
    }()

    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                // Build220: ONE badge, THREE rendering modes, split.
                // Shared 219 badge broke both surfaces: white 0.28
                // square + white luminance wave = no contrast.
                // Lockscreen vibrant tinted it blue, wave invisible;
                // home accented flattened it to a white square.
                // Apple docs: lockscreen = vibrant (luminance only,
                // dark = dark blur, light = bright); home tinted =
                // accented (opaque image -> solid white unless
                // widgetAccentedRenderingMode set; fullColor allowed
                // on iOS for media/logo).
                if renderingMode == .vibrant {
                    // Build221: repo-exact accessory pattern
                    // (Musializer + Harmony NowPlaying widgets):
                    // AccessoryWidgetBackground + one glyph, no
                    // full-slot image. Every full-slot square
                    // image build (209-220) rendered blank/blue
                    // on the lock screen. LaunchLogo is the
                    // white wave on transparency (alpha shape),
                    // compiled into the appex via the app asset
                    // catalog (project.yml, build213); template
                    // rendering tints the alpha shape, vibrant
                    // mode keeps it as the bright glyph on the
                    // system accessory background.
                    AccessoryWidgetBackground()
                    ThemisWaveShape()
                        .fill(Color.white)
                        .padding(side * 0.17)
                } else if let logo = Self.logo {
                    // Home accented + fullColor: exact opaque logo.
                    // keepFullColor stops accented white-square flatten.
                    Image(uiImage: logo)
                        .resizable()
                        .keepFullColor()
                        .scaledToFill()
                } else {
                    Color.black
                }
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: renderingMode == .vibrant ? side / 2 : side * 0.22, style: .continuous))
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
                ThemisLogoBadge()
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
