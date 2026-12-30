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

/// Square THEMIS logo badge (build211): Excel wants ours square,
/// unlike Spotify's circle, with the logo actually visible.
/// Build209 bug: ThemisLogo.imageset is a loose folder in the
/// widget target, so Xcode copied launch-logo*.png into the appex
/// instead of compiling an asset catalog -- Image("ThemisLogo")
/// resolved to nothing and only the blue accessory background
/// showed. Load the bundled PNG directly by its file name.
/// Build210 bug: accessory (lock screen) widgets render vibrant --
/// the system discards colour, keeps alpha only and tints
/// everything one colour, so an opaque black square (alpha 1)
/// plus a white logo (alpha 1) flattened into one solid tinted
/// disc and the logo vanished. keepFullColor cannot save that.
/// Fix is alpha contrast, the way Spotify's mark survives: a
/// translucent square (alpha 0.28) behind a solid template logo
/// (alpha 1). Verified asset: launch-logo is a white mark on
/// transparent, so template rendering cuts the mark out by alpha.
/// In full colour this reads as a frosted square, solid white
/// mark, solid white ring -- square and logo both visible.
/// Build212: Excel -- logo still blank on the lock screen in
/// 211. Stop depending on the loose PNG entirely: draw the
/// THEMIS mark (two crossing sine waves) as vector shapes.
/// Shapes archive and render in vibrant/accessory mode with
/// their alpha intact, so nothing can fail to load. Square
/// fill is dark at alpha 0.45 (211's white 0.28 square plus
/// white mark washed out to blank on light wallpapers);
/// mark + ring are solid white (alpha 1). Vibrant mode keeps
/// the alpha contrast: translucent square, solid mark.
/// Full colour: dark square, white mark -- THEMIS B/W.
struct ThemisMarkShape: Shape {
    var phase: Double  // 0 = upper wave, .pi = lower wave

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let steps = 48
        for i in 0...steps {
            let t = Double(i) / Double(steps)
            let x = rect.minX + rect.width * t
            let y = rect.midY + sin(t * 2 * .pi + phase) * rect.height * 0.32
            if i == 0 { p.move(to: CGPoint(x: x, y: y)) }
            else { p.addLine(to: CGPoint(x: x, y: y)) }
        }
        return p
    }
}

struct ThemisLogoBadge: View {
    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.24, style: .continuous)
                    .fill(Color.black.opacity(0.45))
                ThemisMarkShape(phase: 0)
                    .stroke(Color.white,
                            style: StrokeStyle(lineWidth: side * 0.085,
                                               lineCap: .round))
                    .padding(side * 0.20)
                ThemisMarkShape(phase: .pi)
                    .stroke(Color.white,
                            style: StrokeStyle(lineWidth: side * 0.085,
                                               lineCap: .round))
                    .padding(side * 0.20)
                RoundedRectangle(cornerRadius: side * 0.24, style: .continuous)
                    .strokeBorder(Color.white, lineWidth: max(1, side * 0.03))
            }
            .frame(width: side, height: side)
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
        Button(intent: TogglePlayIntent()) {
            ThemisLogoBadge()
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
    }

    private var rectangular: some View {
        HStack(spacing: 8) {
            ThemisLogoBadge()
                .frame(width: 38, height: 38)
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
        .widgetURL(URL(string: "themis://nowplaying"))
    }

    private var inline: some View {
        Label("\(title) — \(artist)", systemImage: isPlaying ? "waveform" : "pause.fill")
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
        Button(intent: ResumeLastIntent()) {
            ThemisLogoBadge()
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
    }

    /// Rectangular: logo + THEMIS + the last track, tap anywhere to resume.
    private var rectangular: some View {
        Button(intent: ResumeLastIntent()) {
            HStack(spacing: 10) {
                ThemisLogoBadge()
                    .frame(width: 32, height: 32)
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
