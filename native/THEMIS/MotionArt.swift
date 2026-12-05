import SwiftUI
import AVFoundation
import UIKit
import Observation

/// Whether moving covers are used. On by default: the artwork is already the
/// centre of the player, and one tap turns it off for anyone who would rather
/// keep the still or save data.
@Observable
final class AnimatedArt {
    static let shared = AnimatedArt()

    private static let key = "themis.animatedArt"

    var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Self.key) }
    }

    private init() {
        enabled = (UserDefaults.standard.object(forKey: Self.key) as? Bool) ?? true
    }
}

/// Apple's animated cover for one release: the HLS stream plus the square
/// poster, which is 3840 px and therefore the sharpest lock-screen image.
struct MotionCover: Equatable {
    let hls: URL
    let poster: URL?
}

/// Release-level cache. `/motion-art` is a per-artist lookup on the server, and
/// a queue often plays several songs from one album, so ask once.
actor MotionCache {
    static let shared = MotionCache()

    private var covers: [String: MotionCover] = [:]

    func cover(for track: Track) async -> MotionCover? {
        // Do not require an album: tracks without one never animated before.
        // Use a track-specific key so same-album tracks do not share art.
        let album = track.album ?? ""
        let key = track.videoId ?? "\(track.artist)|\(album)|\(track.title)"
        if let hit = covers[key] { return hit }
        guard let apiURL = API.motionArtURL(artist: track.artist, album: album) else {
            return nil
        }
        // Retry a failed fetch: a cold server scrape (Apple lookup)
        // routinely takes longer than one fetch timeout, and a failed
        // fetch is NOT "no animated cover" -- one bad fetch on 3G must
        // not leave a real cover static for the whole song. A
        // definitive "no animated cover" (available == false) is not
        // retried. Nothing is cached as a miss, so a transient "no"
        // never poisons the session either.
        for _ in 0..<3 {
            guard !Task.isCancelled else { return nil }
            if let payload = await MotionPayload.fetch(apiURL) {
                guard payload.available else { return nil }
                let asset = payload.square ?? payload.tall
                guard let hls = asset?.hls else { return nil }
                let poster = payload.square?.poster
                    .flatMap { API.artURL(src: $0.absoluteString, size: 1280) }
                    ?? asset?.poster
                let cover = MotionCover(hls: hls, poster: poster)
                covers[key] = cover
                return cover
            }
            guard !Task.isCancelled else { return nil }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
        return nil
    }
}

/// Muted, looping video. AVPlayerLayer is used instead of SwiftUI's VideoPlayer
/// because there is no transport UI and the cover has to fill its square
/// without letterboxing.
struct MotionVideo: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> MotionLayerView {
        let view = MotionLayerView()
        view.play(url)
        return view
    }

    func updateUIView(_ uiView: MotionLayerView, context: Context) {
        uiView.play(url)
    }

    static func dismantleUIView(_ uiView: MotionLayerView, coordinator: ()) {
        uiView.stop()
    }

    final class MotionLayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }

        private var player: AVPlayer?
        private var loadedURL: URL?
        private var endObserver: NSObjectProtocol?

        func play(_ url: URL) {
            guard loadedURL != url else {
                player?.play()
                return
            }
            stop()
            loadedURL = url
            let item = AVPlayerItem(url: url)
            let player = AVPlayer(playerItem: item)
            player.isMuted = true
            player.actionAtItemEnd = .none
            player.preventsDisplaySleepDuringVideoPlayback = false
            (layer as? AVPlayerLayer)?.player = player
            (layer as? AVPlayerLayer)?.videoGravity = .resizeAspectFill
            self.player = player
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
            ) { [weak player] _ in
                player?.seek(to: .zero)
                player?.play()
            }
            player.play()
        }

        func stop() {
            if let endObserver {
                NotificationCenter.default.removeObserver(endObserver)
                self.endObserver = nil
            }
            player?.pause()
            player = nil
            (layer as? AVPlayerLayer)?.player = nil
            loadedURL = nil
        }

        deinit {
            if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        }
    }
}

/// The player's artwork: the still cover, small. The animated cover
/// never plays in this square any more: when a track has a real
/// animated cover it is the full-screen background of the player
/// (AnimatedArtBackground in NowPlayingView), not the small square.
/// The small badge in the corner is the one-tap way to turn the
/// animation on or off, so it is never buried in Settings. It only
/// appears when a real cover exists (cover != nil).
struct NowPlayingArtwork: View {
    let track: Track?
    var size: CGFloat
    @Binding var color: Color?
    var cover: MotionCover?

    @State private var art = AnimatedArt.shared

    var body: some View {
        ZStack {
            HeroArtwork(url: track?.artURL(size: 1280), size: size, color: $color)

            if cover != nil {
                VStack {
                    Spacer(minLength: 0)
                    HStack {
                        Spacer(minLength: 0)
                        Button {
                            art.enabled.toggle()
                        } label: {
                            WebIcon(name: .videocam_outline, size: 14)
                                .foregroundStyle(Theme.text)
                                .opacity(art.enabled ? 1 : 0.45)
                                .frame(width: 34, height: 34)
                                .liquidGlass(Circle())
                                .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
                        }
                        .buttonStyle(PlainHit())
                        .accessibilityLabel(art.enabled ? "Turn off animated artwork" : "Turn on animated artwork")
                    }
                }
                .padding(10)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.5), radius: 24, y: 14)
    }
}

/// The real animated cover as the full-screen background of the
/// player: the video fills the screen, with the static cover blurred
/// behind it so the screen is never black while the video buffers,
/// and a dark scrim top and bottom so the titles and controls stay
/// legible over moving art. Only for tracks with a real animated
/// cover -- tracks without one show the small static square and no
/// motion at all (the generated Fluid motion is gone).
struct AnimatedArtBackground: View {
    let cover: MotionCover
    let track: Track?

    var body: some View {
        ZStack {
            // Static cover, blurred: the fallback while the video
            // buffers, and the backdrop if it fails to start.
            Artwork(url: track?.artURL(size: 640), fallbacks: track?.artFallbacks ?? [])
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .blur(radius: 60)
            MotionVideo(url: cover.hls)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Legibility scrim: dark at the top (back button) and the
            // bottom (titles, controls), clear in the middle so the
            // motion shows through.
            LinearGradient(
                gradient: Gradient(stops: [
                    .init(color: .black.opacity(0.55), location: 0),
                    .init(color: .black.opacity(0.1), location: 0.3),
                    .init(color: .black.opacity(0.1), location: 0.6),
                    .init(color: .black.opacity(0.75), location: 1),
                ]),
                startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}
