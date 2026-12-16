import SwiftUI

/// Discover: true TikTok paging — full-screen, one song per swipe,
/// snap paging, swipe plays the song you land on.
struct DiscoverView: View {
    @State private var session = Session.shared
    @State private var player = Player.shared
    @State private var feed: [Track] = []
    @State private var loading = true
    @State private var error: String?
    @State private var currentId: String?
    @State private var loadTask: Task<Void, Never>?
    @State private var likedFriends: [String: [SongBubble]] = [:]
    /// The shared trending chart (Home row + this badge), so a rank
    /// here always matches the rank on Home.
    @State private var trending = TrendingStore.shared

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                if loading {
                    WavyLoader()
                } else if let error, feed.isEmpty {
                    ErrorNote(message: error) { loadTask = Task { await load(); loadTask = nil } }.padding(18)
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
                        guard let id, let track = feed.first(where: { $0.id == id }) else { return }
                        if player.current?.id != track.id { playFromHook(track) }
                        Task { await loadBubbles(track) }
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
        .onAppear {
            if feed.isEmpty, loadTask == nil { loadTask = Task { await load(); loadTask = nil } }
            Task { await trending.refresh() }
        }
    }

    private func page(_ track: Track, height: CGFloat) -> some View {
        ZStack(alignment: .bottomLeading) {
            Artwork(url: track.artURL(size: 1280))
                .frame(width: UIScreen.main.bounds.width, height: height)
                .clipped()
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
                        // Dark capsule behind the artist line: readable
                        // even where the artwork itself is near-white
                        // (LUCKI ft. Babyface Ray case).
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.black.opacity(0.62), in: Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 1))
                        .shadow(color: .black.opacity(0.6), radius: 10, x: 0, y: 3)
                    }
                    // Trending now #n, only when this song is on the
                    // chart. White badge, black text, no border.
                    if let rank = trending.rank(for: track) {
                        TrendingBadge(rank: rank)
                    }
                    Text(track.title).font(.system(size: 28, weight: .bold)).foregroundStyle(.white).lineLimit(2)
                        .shadow(color: .black.opacity(0.75), radius: 12, x: 0, y: 2)
                    FollowedByText(artist: track.artist, pill: true)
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
                                    .overlay(Circle().stroke(Color.black, lineWidth: 1.5))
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
            }.padding(.horizontal, 18).padding(.trailing, 68).padding(.bottom, 118)
            // Right side rail: Play + Like with Share/More, like the others.
            // Bottom-anchored in the thumb zone (IG position): More sits
            // just above the friends row, same 118pt/dp as Android.
            VStack(spacing: 12) {
                railButton(icon: "play.fill", label: "Play", active: true, id: "discover-play") { playFromStart(track) }
                railButton(icon: LibraryState.shared.isLiked(track) ? "heart.fill" : "heart", label: "Like", active: LibraryState.shared.isLiked(track), id: "discover-like") { Task { await LibraryState.shared.toggleLike(track) } }
                railButton(icon: "square.and.arrow.up", label: "Share", active: false, id: "discover-share") { ShareCenter.shared.shareArtwork(track: track) }
                railButton(icon: "ellipsis", label: "More", active: false, id: "discover-more") { ActionCenter.shared.present(track) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, 16).padding(.bottom, 152)
        }
        .contentShape(Rectangle())
        .onTapGesture { playFromHook(track) }
        .trackMenu(track)
    }

    private func railButton(icon: String, label: String, active: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 20, weight: .bold))
                    .foregroundStyle(active ? .black : .white)
                    .frame(width: 44, height: 44)
                    .background(active ? Color.white : Color.white.opacity(0.18), in: Circle())
                Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.55), radius: 6, x: 0, y: 2)
            }
        }.accessibilityIdentifier(id)
    }
    /// Land on the hook (~30% in, 20-60s) instead of the intro,
    /// automatically -- no label, progress is the normal position.
    /// Short tracks start at 0.
    private func loadBubbles(_ track: Track) async {
        guard likedFriends[track.id] == nil, let vid = track.videoId else { return }
        let bubbles = (try? await API.shared.songBubbles(videoId: vid)) ?? []
        var seen = Set<String>()
        likedFriends[track.id] = bubbles.filter {
            $0.kind == "like" && seen.insert($0.handle).inserted
        }
    }
    /// Play button: the track normally, from 0:00.
    private func playFromStart(_ track: Track) {
        if player.current?.id == track.id {
            player.seek(0)
            if !player.isPlaying { player.resume() }
        } else {
            player.playSingle(track, startAt: 0)
        }
    }
    private func playFromHook(_ track: Track) {
        let dur = Double(track.durationMs ?? 0) / 1000.0
        let start = dur > 90 ? min(max(dur * 0.3, 20), 60) : 0
        player.playSingle(track, startAt: start)
    }
    private func load() async {
        loading = feed.isEmpty
        error = nil
        for attempt in 0..<3 {
            do {
                feed = try await API.shared.feed(userId: session.userId, section: "discover")
                if currentId == nil { currentId = feed.first?.id }
                if let first = feed.first { Task { await loadBubbles(first) } }
                error = nil; break
            } catch {
                if attempt == 2, feed.isEmpty { self.error = error.localizedDescription }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
        loading = false
    }
}
