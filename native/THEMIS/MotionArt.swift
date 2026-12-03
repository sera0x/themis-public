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
    private var misses: Set<String> = []

    func cover(for track: Track) async -> MotionCover? {
        // Do not require an album: tracks without one never animated before.
        // Use a track-specific key so same-album tracks do not share art.
        let album = track.album ?? ""
        let key = track.videoId ?? "\(track.artist)|\(album)|\(track.title)"
        if let hit = covers[key] { return hit }
        if misses.contains(key) { return nil }
        guard let apiURL = API.motionArtURL(artist: track.artist, album: album) else {
            return nil
        }
        guard let payload = await MotionPayload.fetch(apiURL) else {
            // The fetch itself failed (slow network, timeout). Do NOT cache
            // a miss: the next track change retries, instead of the
            // animation being gone for the rest of the session because of
            // one bad fetch on 3G.
            return nil
        }
        guard payload.available else {
            // The server definitively says there is no animated cover.
            misses.insert(key)
            return nil
        }
        let asset = payload.square ?? payload.tall
        guard let hls = asset?.hls else {
            misses.insert(key)
            return nil
        }
        let poster = payload.square?.poster
            .flatMap { API.artURL(src: $0.absoluteString, size: 1280) }
            ?? asset?.poster
        let cover = MotionCover(hls: hls, poster: poster)
        covers[key] = cover
        return cover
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

/// The player's artwork: the still cover, with Apple's moving cover over it
/// when one exists. The small badge in the corner is the one-tap way to turn
/// the animation on or off, so it is never buried in Settings.
struct NowPlayingArtwork: View {
    let track: Track?
    var size: CGFloat
    @Binding var color: Color?

    @State private var art = AnimatedArt.shared
    @State private var cover: MotionCover?
    @State private var showVideo = false

    var body: some View {
        ZStack {
            // Prism Warp replaces the static cover when it is on and no
            // animated cover is playing (the video already moves).
            if PrismWarp.isOn && !showVideo {
                PrismWarpArtwork(url: track?.artURL(size: 1280), size: size, color: $color)
            } else {
                HeroArtwork(url: track?.artURL(size: 1280), size: size, color: $color)
            }

            if let cover, showVideo, !UIAccessibility.isReduceMotionEnabled {
                MotionVideo(url: cover.hls)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }

            if cover != nil {
                VStack {
                    Spacer(minLength: 0)
                    HStack {
                        Spacer(minLength: 0)
                        Button {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                art.enabled.toggle()
                                showVideo = art.enabled && cover != nil
                            }
                        } label: {
                            WebIcon(name: .videocam_outline, size: 14)
                                .foregroundStyle(Theme.text)
                                .opacity(art.enabled ? 1 : 0.45)
                                .frame(width: 34, height: 34)
                                .background(.ultraThinMaterial, in: Circle())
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
        .task(id: track?.id) {
            cover = nil
            showVideo = false
            guard let track else { return }
            // Fetch the cover even when animation is off: the toggle only
            // appears when a cover exists, so gating the fetch on the
            // setting meant turning it off once removed the way back.
            // Only the video itself is gated on the setting, below.
            let found = await MotionCache.shared.cover(for: track)
            guard !Task.isCancelled else { return }
            cover = found
            withAnimation(.easeInOut(duration: 0.4)) {
                showVideo = art.enabled && found != nil
            }
        }
        .onChange(of: art.enabled) { _, on in
            withAnimation(.easeInOut(duration: 0.3)) {
                showVideo = on && cover != nil
            }
        }
    }
}
