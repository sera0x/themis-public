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
        completion(entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        // The App Group snapshot is empty on the free signing profile
        // (no App Groups entitlement), so fetch the live now-playing
        // state from the server first and fall back to the snapshot.
        Task {
            let current = await serverEntry() ?? entry()
            let refresh = Date().addingTimeInterval(current.snapshot?.isPlaying == true ? 60 : 900)
            completion(Timeline(entries: [current], policy: .after(refresh)))
        }
    }

    /// Fetch the now-playing state the app reported to the server.
    /// Returns nil when the server has nothing (or the fetch fails),
    /// so the caller falls back to the App Group snapshot.
    private func serverEntry() async -> NowPlayingEntry? {
        guard let deviceId = UIDevice.current.identifierForVendor?.uuidString,
              let url = URL(string: "\(ThemisServer.baseURL.absoluteString)/nowplaying?device=\(deviceId)") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["playing"] as? Bool == true,
              let title = json["title"] as? String, !title.isEmpty else { return nil }
        let snapshot = NowPlayingSnapshot(
            title: title,
            artist: json["artist"] as? String ?? "",
            album: json["album"] as? String,
            isPlaying: json["is_playing"] as? Bool ?? true,
            position: (json["position"] as? Double) ?? 0,
            duration: (json["duration"] as? Double) ?? 0,
            updatedAt: Date())
        var image: UIImage?
        // The cover rides inside the payload now: decode it straight
        // out of the JSON, no download. URL fetch is only a fallback.
        if let b64 = json["artwork_b64"] as? String,
           let data = Data(base64Encoded: b64),
           let img = UIImage(data: data) {
            image = img
        } else if let artStr = json["artwork"] as? String, let artURL = URL(string: artStr) {
            // Try the reported art first. The app reports the THEMIS
            // server /artwork URL (the widget reaches the server but
            // not YouTube's CDN reliably). If that fails, fall back to
            // the YouTube CDN sizes for the same video id.
            var candidates: [URL] = [artURL]
            if let vid = URLComponents(url: artURL, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "video_id" })?.value,
               !vid.isEmpty {
                for size in ["hqdefault.jpg", "mqdefault.jpg", "default.jpg"] {
                    if let u = URL(string: "https://i.ytimg.com/vi/\(vid)/\(size)") {
                        candidates.append(u)
                    }
                }
            } else {
                // A raw YouTube URL: try the other sizes for the same video.
                let base = artURL.deletingLastPathComponent()
                for size in ["hqdefault.jpg", "mqdefault.jpg", "default.jpg"] {
                    let u = base.appendingPathComponent(size)
                    if u != artURL { candidates.append(u) }
                }
            }
            for candidate in candidates {
                guard let (imgData, resp) = try? await URLSession.shared.data(from: candidate),
                      (resp as? HTTPURLResponse)?.statusCode == 200,
                      let img = UIImage(data: imgData) else { continue }
                image = img
                break
            }
        }
        return NowPlayingEntry(date: Date(), snapshot: snapshot, artwork: image)
    }

    private func entry() -> NowPlayingEntry {
        let snapshot = NowPlayingSnapshot.load()
        var image: UIImage?
        if let url = ThemisGroup.artworkURL {
            image = UIImage(contentsOfFile: url.path)
        }
        return NowPlayingEntry(date: Date(), snapshot: snapshot, artwork: image)
    }
}

struct NowPlayingWidgetView: View {
    @Environment(\.widgetFamily) private var family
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
            if family == .accessoryCircular || family == .accessoryRectangular || family == .accessoryInline {
                AccessoryWidgetBackground()
            } else {
                Color(red: 0x0D / 255, green: 0x0D / 255, blue: 0x0F / 255)
            }
        }
    }

    // MARK: - Home screen

    private var small: some View {
        ZStack(alignment: .bottomLeading) {
            artworkBackground
            LinearGradient(colors: [.clear, .black.opacity(0.82)],
                           startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(artist)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                progressBar
                    .padding(.top, 2)
            }
            .padding(12)
            .widgetURL(URL(string: "themis://nowplaying"))
        }
    }

    private var medium: some View {
        HStack(spacing: 14) {
            artwork
                .frame(width: 104, height: 104)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: isPlaying ? "waveform" : "pause.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.55))
                    Text(isPlaying ? "PLAYING" : "PAUSED")
                        .font(.system(size: 9, weight: .semibold))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.55))
                }
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(artist)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    progressBar
                    if let snapshot = entry.snapshot, snapshot.duration > 1 {
                        Text(clock(snapshot.estimatedPosition))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .widgetURL(URL(string: "themis://nowplaying"))
    }

    // MARK: - Lock screen

    private var circular: some View {
        ZStack {
            filledArtwork
            Color.black.opacity(0.28)
            Image(systemName: isPlaying ? "waveform" : "play.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
        }
        .widgetURL(URL(string: "themis://nowplaying"))
    }

    private var rectangular: some View {
        HStack(spacing: 8) {
            filledArtwork
                .frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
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
        }
        .widgetURL(URL(string: "themis://nowplaying"))
    }

    private var inline: some View {
        Label("\(title) — \(artist)", systemImage: isPlaying ? "waveform" : "pause.fill")
            .widgetURL(URL(string: "themis://nowplaying"))
    }

    // MARK: - Pieces

    @ViewBuilder private var artwork: some View {
        if let image = entry.artwork {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            Color(red: 0.11, green: 0.11, blue: 0.13)
        }
    }

    /// A square, filled cover that also has a placeholder note, for the small
    /// shapes where the art is not merely a background.
    private var filledArtwork: some View {
        ZStack {
            Color(red: 0.11, green: 0.11, blue: 0.13)
            if let image = entry.artwork {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 28))
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
    }

    private var artworkBackground: some View {
        ZStack {
            Color(red: 0x0D / 255, green: 0x0D / 255, blue: 0x0F / 255)
            artwork
        }
    }

    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.22))
                Capsule().fill(Color.white)
                    .frame(width: max(0, min(1, entry.snapshot?.fraction ?? 0)) * geo.size.width)
            }
        }
        .frame(height: 3)
    }

    private var title: String { entry.snapshot?.title ?? "Nothing playing" }
    private var artist: String { entry.snapshot?.artist ?? "Open THEMIS" }
    private var isPlaying: Bool { entry.snapshot?.isPlaying ?? false }

    private func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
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

@main
struct THEMISWidgets: WidgetBundle {
    var body: some Widget {
        THEMISNowPlayingWidget()
    }
}
