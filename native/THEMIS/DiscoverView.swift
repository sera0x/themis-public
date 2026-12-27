import SwiftUI
import AVFoundation

/// Discover: true TikTok paging — full-screen, one song per swipe,
/// snap paging. Settling on a page autoplays a best-part PREVIEW
/// on Player's separate preview player: the listener's current
/// song pauses (queue/current never replaced) and resumes when
/// Discover is left. Only the Play button starts a song for real,
/// from 0:00.
struct DiscoverView: View {
    @State private var session = Session.shared
    @State private var player = Player.shared
    @State private var nav = Navigation.shared
    @State private var actions = ActionCenter.shared
    /// Bundle 183 (orphan preview): Discover is only allowed
    /// to START a preview while it is the visible surface.
    /// onDisappear alone was not enough -- it does not fire
    /// when a sheet/overlay covers Discover, and a feed load
    /// finishing after a tab switch scheduled a preview onto
    /// whatever tab the listener had moved to, with nothing
    /// left to stop it. Every leave path flips isVisible off
    /// and bumps generation; every async completion checks
    /// both before it may make a sound.
    @State private var isVisible = false
    @State private var generation = 0
    /// Fresh feed fetched (or fetching) this session: the
    /// cached paint refreshes once, not on every tab visit.
    @State private var didRefresh = false
    @State private var feed: [Track] = []
    @State private var loading = true
    @State private var error: String?
    @State private var currentId: String?
    @State private var loadTask: Task<Void, Never>?
    @State private var previewTask: Task<Void, Never>?
    /// Muted video layer for the settled page only (build 144).
    @State private var videoTask: Task<Void, Never>?
    @State private var videoFor: String?
    @State private var videoResolved: OnDeviceResolver.Resolved?
    @State private var likedFriends: [String: [SongBubble]] = [:]
    /// The shared trending chart (Home row + this badge), so a rank
    /// here always matches the rank on Home.
    @State private var trending = TrendingStore.shared
    @State private var downloads = DownloadStore.shared

    /// Bottom inset clearing the MainTabs dock (docked tab bar +
    /// miniplayer + download pill), measured from the physical
    /// screen bottom (this page ignores the safe area): 34
    /// home-indicator safe area inside the bar + 56 docked tab
    /// bar above it + 4 clearance, so the text stack / rail sit
    /// just above the
    /// topmost dock element. Build 133 used 12 clearance, 135
    /// used 8, and the stack still floated too high over the
    /// miniplayer (Excel: bring it down a bit more); the
    /// download pill is 50 tall (32 button + 9+9 padding), not 44,
    /// so its term is 8 spacing + 50 — same 4 clearance in every
    /// state, never behind the dock.
    private var dockInset: CGFloat {
        var inset: CGFloat = 34 + 56 + 4
        if player.hasTrack { inset += 8 + 56 }
        if downloads.pillVisible { inset += 8 + 50 }
        return inset
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                if loading {
                    WavyLoader().centeredLoader()
                } else if feed.isEmpty {
                    // Bundle 186: empty feed is an error state with
                    // retry, never blank black.
                    ErrorNote(message: error ?? "Could not load Discover songs.") {
                        didRefresh = false
                        loadTask = Task { await load(); loadTask = nil }
                    }.padding(18)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            ForEach(feed) { track in
                                page(track, height: geo.size.height)
                                    .frame(width: geo.size.width, height: geo.size.height).clipped()
                                    .id(track.id)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $currentId)
                    .contentMargins(0, for: .scrollContent)
                    .ignoresSafeArea()
                    .onChange(of: currentId) { _, id in
                        // Scroll momentum can settle a page after
                        // the tab switch: never preview from
                        // off-screen (bundle 183).
                        guard isVisible, let id,
                              let track = feed.first(where: { $0.id == id }) else { return }
                        Task { await loadBubbles(track) }
                        schedulePreview(track)
                    }
                }
                // Top scrim so the header stays readable over light art.
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.55), location: 0),
                    .init(color: .black.opacity(0.28), location: 0.55),
                    .init(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom)
                .frame(maxWidth: .infinity)
                .frame(height: 150)
                .frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                VStack {
                    HStack {
                        Text("Discover").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.55), radius: 8, x: 0, y: 2)
                        Spacer()
                    }.padding(.horizontal, 18).padding(.top, 92)
                    Spacer()
                }
            }
        }
        // Full-screen pages: geo must be screen height, not safe-area
        // height, or the next cover peeks under the dock.
        .ignoresSafeArea()
        .onAppear { enter() }
        .onDisappear { leave() }
        // Leave paths onDisappear cannot see (bundle 183):
        // the tab switch itself (this view stays alive in the
        // TabView, so onChange still fires off-screen), the
        // Circle/Blend/DJ overlays, and the artist sheet --
        // none of them disappear Discover, so a resolving
        // preview used to start, and keep playing, underneath
        // them. Returning re-enters and restarts the settled
        // page's preview.
        .onChange(of: nav.tab) { _, tab in
            if tab == .discover { enter() } else { leave() }
        }
        .onChange(of: nav.showCircle) { _, showing in
            if showing { leave() } else if nav.tab == .discover { enter() }
        }
        .onChange(of: nav.showBlend) { _, showing in
            if showing { leave() } else if nav.tab == .discover { enter() }
        }
        .onChange(of: nav.showDJ) { _, showing in
            if showing { leave() } else if nav.tab == .discover { enter() }
        }
        .onChange(of: actions.artist) { _, artist in
            if artist != nil { leave() }
            else if nav.tab == .discover { enter() }
        }
        .onChange(of: nav.showSettings) { _, showing in
            if showing { leave() }
            else if nav.tab == .discover { enter() }
        }
        // Full player covering Discover (MainTabs sets this):
        // leave under it, re-enter when it closes back here.
        .onChange(of: nav.discoverCovered) { _, covered in
            if covered { leave() }
            else if nav.tab == .discover { enter() }
        }
    }

    private func page(_ track: Track, height: CGFloat) -> some View {
        ZStack(alignment: .bottomLeading) {
            Artwork(url: track.artURL(size: 1280))
                .frame(width: UIScreen.main.bounds.width, height: height)
                .clipped()
            // Muted 240p video over the cover, settled page only;
            // cover underneath is the instant/silent fallback.
            if currentId == track.id, videoFor == track.id,
               player.previewTrackId == track.id,
               let videoResolved {
                DiscoverVideoLayer(
                    resolved: videoResolved,
                    startSeconds: player.previewStartSeconds)
                    .frame(width: UIScreen.main.bounds.width,
                           height: height)
                    .clipped()
                    .allowsHitTesting(false)
            }
            // Bottom scrim: clear over the art, then dark enough by
            // the artist line (~70% height) that white text reads
            // even over near-white artwork.
            LinearGradient(stops: [
                .init(color: .clear, location: 0.32),
                .init(color: .black.opacity(0.58), location: 0.60),
                .init(color: .black.opacity(0.86), location: 0.80),
                .init(color: .black.opacity(0.96), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Button { ActionCenter.shared.openArtist(track.artist) } label: {
                        HStack(spacing: 8) {
                            AsyncImage(url: track.artURL(size: 160)) { img in img.resizable().scaledToFill() } placeholder: { Circle().fill(.white.opacity(0.2)) }
                                .frame(width: 36, height: 36).clipShape(Circle())
                                .shadow(color: .black.opacity(0.55), radius: 6, x: 0, y: 2)
                            Text(track.artist).font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.75), radius: 10, x: 0, y: 2)
                        }
                        .contentShape(Rectangle())
                        // Bundle 187 (Excel Dec 27): borderless --
                        // no capsule/glass behind the artist line.
                        // The bottom scrim + text shadow carry
                        // legibility over bright art instead.
                    }
                    // Bundle 185: no "Trending now #n" pill on the
                    // art (Excel Dec 26, clean art). Chart rank
                    // lives on Home's row order, not drawn here.
                    Text(track.title).font(.system(size: 28, weight: .bold)).foregroundStyle(.white).lineLimit(2)
                        .shadow(color: .black.opacity(0.75), radius: 12, x: 0, y: 2)
                    if player.previewTrackId == track.id {
                        // Bundle 187: plain text, no white pill.
                        Text("Previewing")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.75), radius: 8, x: 0, y: 2)
                            .accessibilityIdentifier("discover-previewing")
                    }
                    // Bundle 187: pill: false = no capsule/stroke.
                    FollowedByText(artist: track.artist, pill: false)
                    if let friends = likedFriends[track.id], !friends.isEmpty {
                        HStack(spacing: 8) {
                            HStack(spacing: -8) {
                                ForEach(Array(friends.prefix(3))) { f in
                                    ZStack {
                                        Circle().fill(Color.white.opacity(0.2))
                                        if !f.picture.isEmpty, let url = API.mediaURL(f.picture) {
                                            Artwork(url: url).clipShape(Circle())
                                        } else {
                                            Text(String(f.displayName.prefix(1)).uppercased())
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .frame(width: 26, height: 26)
                                }
                            }
                            Text("Your friends also liked this")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.55), radius: 6, x: 0, y: 2)
                        }
                        .padding(.top, 10)
                        .accessibilityIdentifier("discover-friends-liked")
                    }
                }
                Spacer()
            }.padding(.horizontal, 18).padding(.trailing, 68).padding(.bottom, dockInset)
            // Right side rail: Play + Like with Share/More, like the others.
            // Bottom-anchored in the thumb zone (IG position): More sits
            // just above the friends row, same dock inset as Android.
            VStack(spacing: 12) {
                railButton(icon: player.current?.id == track.id && player.isPlaying ? "pause.fill" : "play.fill",
                           label: player.current?.id == track.id && player.isPlaying ? "Pause" : "Play",
                           active: true, id: "discover-play", filled: true) { playFromStart(track) }
                railButton(icon: LibraryState.shared.isLiked(track) ? "heart.fill" : "heart", label: "Like", active: LibraryState.shared.isLiked(track), id: "discover-like") { Task { await LibraryState.shared.toggleLike(track) } }
                railButton(icon: "square.and.arrow.up", label: "Share", active: false, id: "discover-share") { ShareCenter.shared.shareArtwork(track: track) }
                railButton(icon: "ellipsis", label: "More", active: false, id: "discover-more") { ActionCenter.shared.present(track) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, 16).padding(.bottom, dockInset)
        }
        .contentShape(Rectangle())
        .trackMenu(track)
    }

    private func railButton(icon: String, label: String, active: Bool, id: String, filled: Bool = false, action: @escaping () -> Void) -> some View {
        // Bundle 187 (Excel Dec 27): Play/Pause keeps the white
        // circle (black glyph); Like/Share/More are borderless
        // -- no circle background/border, icon + label with
        // shadow only. Artist name and Previewing likewise
        // have no capsule/pill. 44pt frame is the tap target.
        Button(action: action) {
            VStack(spacing: 4) {
                // Bundle191 slim: play glyph 20 / side glyphs 18,
                // play disc 34; 44pt hit frame unchanged.
                Image(systemName: icon)
                    .font(.system(size: filled ? 20 : 18, weight: .bold))
                    .foregroundStyle(filled ? .black : .white)
                    .shadow(color: .black.opacity(filled ? 0 : 0.55), radius: 6, x: 0, y: 2)
                    .frame(width: 44, height: 44)
                    .background {
                        if filled {
                            Circle().fill(.white)
                                .frame(width: 34, height: 34)
                        }
                    }
                    .contentShape(Rectangle())
                Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.55), radius: 6, x: 0, y: 2)
            }
        }.accessibilityIdentifier(id)
    }
    private func loadBubbles(_ track: Track) async {
        guard likedFriends[track.id] == nil, let vid = track.videoId else { return }
        let bubbles = (try? await API.shared.songBubbles(videoId: vid)) ?? []
        var seen = Set<String>()
        likedFriends[track.id] = bubbles.filter {
            $0.kind == "like" && seen.insert($0.handle).inserted
        }
    }
    /// Discover became the visible surface. Idempotent: tab
    /// change + onAppear can both fire for one arrival.
    private func enter() {
        guard nav.tab == .discover, !nav.discoverCovered,
              !nav.showCircle, !nav.showBlend, !nav.showDJ,
              !nav.showSettings, actions.artist == nil else { return }
        if isVisible { return }
        isVisible = true
        generation += 1
        // Paint first (bundle 183 slow load): last session's
        // feed renders instantly, the fresh fetch runs behind
        // it and only replaces the cache -- never the pages
        // under the listener's finger.
        if feed.isEmpty, let cached = Self.cachedFeed() {
            feed = cached
            if currentId == nil { currentId = cached.first?.id }
            loading = false
        }
        if loadTask == nil, !didRefresh {
            didRefresh = true
            loadTask = Task { await load(); loadTask = nil }
        }
        if let id = currentId,
           let track = feed.first(where: { $0.id == id }) {
            schedulePreview(track)
        }
        Task { await trending.refresh() }
    }

    /// Discover stopped being the visible surface, by ANY
    /// path. Hands playback back: a resolving preview is
    /// cancelled before it can start, a playing one stops,
    /// and the paused current song resumes where it left
    /// off. Idempotent -- tab change and onDisappear can
    /// both fire for one departure; the second is a no-op
    /// and must not resume anything twice.
    private func leave() {
        guard isVisible else {
            // Still stop a Discover preview if one somehow
            // outlived its leave (owner-scoped: a note/recap
            // preview is never touched).
            player.stopSongPreview(owner: .discover)
            return
        }
        isVisible = false
        generation += 1
        previewTask?.cancel(); previewTask = nil
        videoTask?.cancel(); videoTask = nil
        videoFor = nil; videoResolved = nil
        player.stopSongPreview(owner: .discover)
    }

    /// Settle-debounced autoplay preview: a fast swipe-through
    /// must not fire a resolve per page, and the preview never
    /// replaces the queue — Player pauses the current song and
    /// resumes it on stop (leaving Discover). Bundle 183: the
    /// debounce captures the visibility generation, so a
    /// leave during the wait (or a leave-and-return) can
    /// never start this page's preview off-screen.
    private func schedulePreview(_ track: Track) {
        guard isVisible else { return }
        let gen = generation
        previewTask?.cancel()
        videoTask?.cancel()
        videoFor = nil; videoResolved = nil
        previewTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, isVisible,
                  generation == gen, currentId == track.id else { return }
            player.startSongPreview(track: track, owner: .discover)
            scheduleVideo(track)
        }
    }

    /// Resolve the muted video layer for the settled page only:
    /// OMV id preferred, itag 133, no next-page prefetch, skipped
    /// entirely in Low Data / Data saver (motionGate) or when the
    /// setting is off. Any failure = cover, silently.
    private func scheduleVideo(_ track: Track) {
        guard isVisible, AnimatedArt.shared.discoverVideo,
              !player.motionGate.blocked,
              let target = track.omvVideoId ?? track.videoId,
              !target.isEmpty else { return }
        let gen = generation
        videoTask = Task {
            let resolved = await OnDeviceResolver
                .resolveVideoLow(videoId: target)
            guard !Task.isCancelled, isVisible,
                  generation == gen, currentId == track.id,
                  let resolved else { return }
            videoResolved = resolved
            videoFor = track.id
        }
    }
    /// Play button: the track normally, from 0:00. Explicit play
    /// owns playback, so the preview stops without resuming the
    /// song it paused.
    private func playFromStart(_ track: Track) {
        previewTask?.cancel(); previewTask = nil
        videoTask?.cancel(); videoTask = nil
        videoFor = nil; videoResolved = nil
        // Bundle 183: actually stop the preview, not just its
        // schedule -- the same-track toggle path never went
        // through play(), so a playing/resolving preview kept
        // sounding over the pause/resume it was meant to hand
        // over to. No resume: explicit play owns playback.
        player.stopRecapPreview(resumePrevious: false)
        if player.current?.id == track.id {
            if player.isPlaying { player.pause() } else { player.resume() }
        } else {
            player.playSingle(track, startAt: 0, artist: track.artist)
        }
    }
    /// Last session's feed, for instant first paint. Capped
    /// age: week-old recommendations are worse than a spinner.
    private static let feedCacheKey = "discoverFeedCacheV1"
    private static let feedCacheDateKey = "discoverFeedCacheV1Date"
    private static func cachedFeed() -> [Track]? {
        let defaults = UserDefaults.standard
        let saved = defaults.double(forKey: feedCacheDateKey)
        guard saved > 0,
              Date().timeIntervalSince1970 - saved < 7 * 24 * 3600,
              let data = defaults.data(forKey: feedCacheKey),
              let tracks = try? JSONDecoder().decode([Track].self,
                                                     from: data),
              !tracks.isEmpty else { return nil }
        return tracks.filter { $0.isPlayable }
    }
    private static func cacheFeed(_ tracks: [Track]) {
        guard let data = try? JSONEncoder().encode(tracks) else { return }
        UserDefaults.standard.set(data, forKey: feedCacheKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970,
                                  forKey: feedCacheDateKey)
    }

    private func load() async {
        // Spinner only when there is nothing to paint. With a
        // cached feed on screen this fetch is background-only.
        loading = feed.isEmpty
        error = nil
        for attempt in 0..<3 {
            do {
                // Bundle 183 slow load: 8s cap per attempt.
                // The session default is 30s (waitsForConnectivity),
                // so three attempts could spin for ~93s.
                let fresh = try await API.shared.feed(
                    userId: session.userId, section: "discover",
                    timeout: 8)
                Self.cacheFeed(fresh)
                if feed.isEmpty {
                    feed = fresh
                    if currentId == nil { currentId = fresh.first?.id }
                    // The orphan-preview root cause: this used
                    // to schedule unconditionally, so a slow
                    // load finishing after the listener left
                    // Discover started a preview on the new tab
                    // with nothing left to stop it. Only a
                    // visible Discover may schedule, and only
                    // for the page actually settled on.
                    if isVisible, let id = currentId,
                       let track = feed.first(where: { $0.id == id }) {
                        Task { await loadBubbles(track) }
                        schedulePreview(track)
                    }
                }
                // Cached pages already painted stay put; the
                // fresh feed is next session's instant paint.
                error = nil; break
            } catch {
                if attempt == 2, feed.isEmpty { self.error = error.localizedDescription }
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
        }
        loading = false
        // Nothing painted and nothing fetched: let the next
        // entry retry instead of latching the error screen.
        if feed.isEmpty { didRefresh = false }
    }
}


/// Muted low-res video over the Discover cover (build 144). The
/// audio preview stays the only audible owner; this layer is
/// decorative: muted, forward buffer capped ~6s, peak bitrate
/// capped (350 kbps cellular / 700 kbps Wi-Fi), seeked to the
/// preview's best-part start. Cover underneath shows instantly
/// and returns silently on failure or a >2s stall.
struct DiscoverVideoLayer: View {
    let resolved: OnDeviceResolver.Resolved
    let startSeconds: Double
    @State private var avPlayer: AVPlayer?
    @State private var ready = false
    @State private var failed = false
    @State private var sought = false

    var body: some View {
        ZStack {
            if !failed, let avPlayer {
                PlayerLayerView(player: avPlayer)
                    .opacity(ready ? 1 : 0)
            }
        }
        .accessibilityIdentifier(ready && !failed
            ? "discover-video" : "discover-video-loading")
        .task(id: resolved.url) { await run() }
        .onChange(of: startSeconds) { _, start in
            // Hook start lands async after the preview starts;
            // seek once it is known (drift <1s is fine here).
            guard start > 1, !sought, let avPlayer else { return }
            sought = true
            Task {
                _ = await avPlayer.seek(
                    to: CMTime(seconds: start, preferredTimescale: 600),
                    toleranceBefore: CMTime(seconds: 0.35,
                                            preferredTimescale: 600),
                    toleranceAfter: CMTime(seconds: 0.35,
                                           preferredTimescale: 600))
            }
        }
        .onDisappear {
            avPlayer?.pause()
            avPlayer?.replaceCurrentItem(with: nil)
            avPlayer = nil
        }
    }

    private func run() async {
        let asset = AVURLAsset(url: resolved.url, options: [
            "AVURLAssetHTTPHeaderFieldsKey": resolved.headers])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 6
        item.preferredPeakBitRate = Connectivity.shared.isExpensive
            ? 350_000 : 700_000
        let p = AVPlayer(playerItem: item)
        p.isMuted = true
        p.volume = 0
        avPlayer = p
        if startSeconds > 1 {
            sought = true
            _ = await p.seek(
                to: CMTime(seconds: startSeconds,
                           preferredTimescale: 600),
                toleranceBefore: CMTime(seconds: 0.35,
                                        preferredTimescale: 600),
                toleranceAfter: CMTime(seconds: 0.35,
                                       preferredTimescale: 600))
        }
        p.play()
        var waitingSince: Date?
        while !Task.isCancelled {
            if item.status == .failed {
                failed = true
                return
            }
            if item.status == .readyToPlay,
               p.timeControlStatus == .playing {
                ready = true
                waitingSince = nil
            } else if ready,
                      p.timeControlStatus == .waitingToPlayAtSpecifiedRate {
                // Stall >2s after first frame: hide, cover
                // returns, audio preview keeps playing.
                if let since = waitingSince {
                    if Date().timeIntervalSince(since) > 2 {
                        failed = true
                        p.pause()
                        return
                    }
                } else {
                    waitingSince = Date()
                }
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }
}

/// AVPlayerLayer host, aspect-fill, clear background so the
/// cover shows through until the first video frame is ready.
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.backgroundColor = .clear
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        view.playerLayer.backgroundColor = UIColor.clear.cgColor
        return view
    }

    func updateUIView(_ view: PlayerLayerUIView, context: Context) {
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
        }
    }
}

final class PlayerLayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
