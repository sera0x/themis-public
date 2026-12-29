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

    /// Muted low-res video over the Discover cover (build 144).
    private static let discoverVideoKey = "themis.discoverVideo"
    var discoverVideo: Bool {
        didSet {
            UserDefaults.standard.set(discoverVideo,
                                      forKey: Self.discoverVideoKey)
        }
    }

    private init() {
        // Experimental Fluid/diag animated art removed: purge its
        // on-device still videos and stored diagnostic flag once.
        UserDefaults.standard.removeObject(forKey: "themis.animatedArtDiag")
        if let support = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first {
            try? FileManager.default.removeItem(
                at: support.appendingPathComponent("fluid-art", isDirectory: true))
        }
        enabled = (UserDefaults.standard.object(forKey: Self.key) as? Bool) ?? true
        discoverVideo = (UserDefaults.standard.object(
            forKey: Self.discoverVideoKey) as? Bool) ?? true
    }
}

/// Apple's animated cover for one release: the HLS stream plus the square
/// poster, which is 3840 px and therefore the sharpest lock-screen image.
struct MotionCover: Equatable {
    let hls: URL
    let poster: URL?
    /// The server-converted mp4 for the same asset, for MotionVideo to
    /// fall back to if this phone will not play the raw HLS.
    let mp4: URL?
}

/// Release-level cache. `/motion-art` is a per-artist lookup on the server, and
/// a queue often plays several songs from one album, so ask once.
actor MotionCache {
    static let shared = MotionCache()

    private var covers: [String: MotionCover] = [:]
    private var inFlight: [String: Task<MotionCover?, Never>] = [:]

    func cover(for track: Track) async -> MotionCover? {
        // Build 172: same normalised album key as the lock screen
        // (Player.animatedAlbumKey). The old per-videoId key made
        // every track on an album refetch/re-race its own cover,
        // so in-app and lockscreen animated state disagreed by
        // track. One album = one animated asset, shared.
        let album = track.album ?? ""
        let key = Player.animatedAlbumKey(for: track)
        if let hit = covers[key] { return hit }
        if let running = inFlight[key] {
            PlaybackDiag.bump("anim-fetch-dedupe")
            return await running.value
        }
        let task = Task<MotionCover?, Never> { [self] in
            await self.fetchCover(track: track, album: album, key: key)
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        return result
    }

    private func fetchCover(track: Track, album: String, key: String) async -> MotionCover? {
        guard let apiURL = API.motionArtURL(artist: track.artist, album: album, title: track.title) else {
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
            if let payload = await MotionPayloadCache.shared.fetch(apiURL) {
                guard payload.available else { return nil }
                let asset = payload.square ?? payload.tall
                // Build 173: an mp4-only payload (hls nil) is still
                // a real cover; play the mp4 as the primary source
                // instead of reporting no motion in-app.
                let mp4Only = payload.square != nil ? payload.mp4 : payload.mp4_tall
                guard let hls = asset?.hls ?? mp4Only else { return nil }
                let poster = payload.square?.poster
                    .flatMap { API.artURL(src: $0.absoluteString, size: 1280) }
                    ?? asset?.poster
                // The mp4 for the asset actually picked: square's mp4
                // when the square asset was picked, else the tall one.
                let mp4 = payload.square != nil ? payload.mp4 : payload.mp4_tall
                let cover = MotionCover(hls: hls, poster: poster, mp4: mp4)
                covers[key] = cover
                // Bundle 182: bound the release cache (was unbounded).
                while covers.count > 60 {
                    guard let victim = covers.keys.first(
                        where: { $0 != key }) else { break }
                    covers.removeValue(forKey: victim)
                }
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
    let fallback: URL?

    func makeUIView(context: Context) -> MotionLayerView {
        let view = MotionLayerView()
        view.play(url, fallback: fallback)
        return view
    }

    func updateUIView(_ uiView: MotionLayerView, context: Context) {
        uiView.play(url, fallback: fallback)
    }

    static func dismantleUIView(_ uiView: MotionLayerView, coordinator: ()) {
        uiView.stop()
    }

    final class MotionLayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }

        private var player: AVPlayer?
        private var loadedURL: URL?
        private var fallbackURL: URL?
        private var failedURL: URL?
        private var endObserver: NSObjectProtocol?
        private var failObserver: NSObjectProtocol?
        private var statusObservation: NSKeyValueObservation?
        private var backgroundObserver: NSObjectProtocol?
        private var foregroundObserver: NSObjectProtocol?

        func play(_ url: URL, fallback: URL? = nil) {
            // A URL that already failed on this view goes straight to
            // its fallback: without this, a later SwiftUI update would
            // restart the broken stream and loop forever.
            let target = (url == failedURL && fallback != nil && fallback != url) ? fallback! : url
            let targetFallback = target == url ? fallback : nil
            guard loadedURL != target else {
                player?.play()
                return
            }
            stop()
            loadedURL = target
            fallbackURL = targetFallback
            let item = AVPlayerItem(url: target)
            // Bundle 182: the square is ~312pt; uncapped HLS
            // could decode a full-size stream beside the audio
            // players. Cap decode + bitrate to the display.
            item.preferredMaximumResolution = CGSize(width: 720, height: 720)
            item.preferredPeakBitRate = 1_500_000
            item.preferredForwardBufferDuration = 4
            let player = AVPlayer(playerItem: item)
            player.isMuted = true
            player.actionAtItemEnd = .none
            player.preventsDisplaySleepDuringVideoPlayback = false
            (layer as? AVPlayerLayer)?.player = player
            (layer as? AVPlayerLayer)?.videoGravity = .resizeAspectFill // build 162: crop-fill square, no letterbox bars
            self.player = player
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
            ) { [weak player] _ in
                player?.seek(to: .zero)
                player?.play()
            }
            // The raw Apple HLS is a standard stream and normally plays,
            // but if this phone will not play it, the server-converted
            // mp4 for the same release plays instead of a frozen frame.
            failObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.failedURL = self.loadedURL
                if let fallback = self.fallbackURL {
                    self.play(fallback)
                }
            }
            // Build 169: a stream that fails to LOAD never posts
            // FailedToPlayToEndTime -- it just sits on the poster
            // forever ("animated art not working" with a real
            // cover present). Watch item status and fall back to
            // the server mp4 on .failed, same as end-failure.
            statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
                guard item.status == .failed else { return }
                DispatchQueue.main.async {
                    guard let self, self.loadedURL == target else { return }
                    PlaybackDiag.bump("anim-inapp-fallback")
                    self.failedURL = self.loadedURL
                    if let fallback = self.fallbackURL {
                        self.play(fallback)
                    }
                }
            }
            player.play()
            // Bundle 182: a muted cover video must not keep
            // decoding in the background beside the music --
            // that footprint is part of the background kill.
            if backgroundObserver == nil {
                backgroundObserver = NotificationCenter.default.addObserver(
                    forName: UIApplication.didEnterBackgroundNotification,
                    object: nil, queue: .main
                ) { [weak self] _ in self?.player?.pause() }
                foregroundObserver = NotificationCenter.default.addObserver(
                    forName: UIApplication.willEnterForegroundNotification,
                    object: nil, queue: .main
                ) { [weak self] _ in
                    guard let self, self.loadedURL != nil else { return }
                    self.player?.play()
                }
            }
        }

        func stop() {
            statusObservation?.invalidate()
            statusObservation = nil
            if let endObserver {
                NotificationCenter.default.removeObserver(endObserver)
                self.endObserver = nil
            }
            if let failObserver {
                NotificationCenter.default.removeObserver(failObserver)
                self.failObserver = nil
            }
            player?.pause()
            player = nil
            (layer as? AVPlayerLayer)?.player = nil
            loadedURL = nil
            fallbackURL = nil
        }

        deinit {
            if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
            if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
            if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
            if let foregroundObserver { NotificationCenter.default.removeObserver(foregroundObserver) }
        }
    }
}

/// The player's artwork: the still cover, small -- and, for a track
/// with a real animated cover, the motion plays INSIDE this square
/// (1.17dn). Full-screen animated is lockscreen only; in-app the
/// video is the square's content, layered over the static cover so
/// a slow/failed video still shows the art. The small badge in the
/// corner is the one-tap way to turn the animation on or off, so it
/// is never buried in Settings. It only appears when a real cover
/// exists (cover != nil).
struct NowPlayingArtwork: View {
    let track: Track?
    var size: CGFloat
    /// Bundle203 fluid/fullscreen crop height (nil = square).
    var height: CGFloat? = nil
    @Binding var color: Color?
    var cover: MotionCover?
    @State private var connectivity = Connectivity.shared
    /// Motion plays in the square (== NowPlayingView.bigAnimated:
    /// a real cover, animation on, Low Data off, Reduce Motion off).
    var motionActive: Bool = false
    @State private var art = AnimatedArt.shared

    /// The in-app motion source: HLS first on Wi-Fi, server mp4 only
    /// on cellular (1.17dr). Nil when there is no playable source on
    /// this connection (cellular with no mp4).
    private func motionSource(for cover: MotionCover) -> (URL, URL?)? {
        if connectivity.isExpensive {
            guard let mp4 = cover.mp4 else { return nil }
            return (mp4, nil)
        }
        return (cover.hls, cover.mp4)
    }

    var body: some View {
        ZStack {
            // 768, not 1280: the square is ~312pt, and the 1280 sleeve
            // (up to ~580KB) timed out on mobile data leaving the
            // player cover blank while fallbacks waited behind it.
            HeroArtwork(url: track?.artURL(size: 768), fallbacks: track?.artFallbacks ?? [], placeholderInitial: track?.displayTitle, size: size, height: height, color: $color)

            // (1.17dn) Motion in the square: the video fills the
            // square over the static cover. Same source the
            // full-screen background used (hls, mp4 fallback).
            // (1.17dr) Never play raw HLS on cellular: on a metered
            // connection the server mp4 is the only source (HLS is
            // Wi-Fi only). Without an mp4 there is no motion, and
            // the static cover underneath shows instead.
            if motionActive, let cover, let motion = motionSource(for: cover) {
                MotionVideo(url: motion.0, fallback: motion.1)
                    .frame(width: size, height: height ?? size)
            }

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
                                // Bundle201: bare glyph, no glass circle.
                                .shadow(color: .black.opacity(0.7), radius: 3, y: 1)
                        }
                        .buttonStyle(PlainHit())
                        .accessibilityLabel(art.enabled ? "Turn off animated artwork" : "Turn on animated artwork")
                    }
                }
                .padding(10)
            }
        }
        .frame(width: size, height: height ?? size)
        // (1.17dp) The frame is 312pt, exactly the 1.17dh size -- but
        // the motion layer was never clipped to the rounded rect, so
        // on animated tracks (RKS) its square corners stuck out past
        // the still beneath and the art read as bigger than the
        // square. Same corner radius as the still.
        .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius, style: .continuous))
        .shadow(color: .black.opacity(0.5), radius: 24, y: 14)
    }
}

