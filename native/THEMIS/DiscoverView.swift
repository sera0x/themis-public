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
                    .ignoresSafeArea()
                    .onChange(of: currentId) { _, id in
                        guard let id, let track = feed.first(where: { $0.id == id }) else { return }
                        if player.current?.id != track.id { player.playSingle(track) }
                    }
                }
                VStack {
                    HStack {
                        Text("Discover").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                        Spacer()
                    }.padding(.horizontal, 18).padding(.top, 54)
                    Spacer()
                }
            }
        }
        .onAppear { if feed.isEmpty, loadTask == nil { loadTask = Task { await load(); loadTask = nil } } }
    }

    private func page(_ track: Track, height: CGFloat) -> some View {
        ZStack(alignment: .bottomLeading) {
            Artwork(url: track.artURL(size: 1280))
                .frame(width: UIScreen.main.bounds.width, height: height)
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Button { ActionCenter.shared.openArtist(track.artist) } label: {
                        HStack(spacing: 8) {
                            AsyncImage(url: track.artURL(size: 160)) { img in img.resizable().scaledToFill() } placeholder: { Circle().fill(.white.opacity(0.2)) }
                                .frame(width: 36, height: 36).clipShape(Circle())
                            Text(track.artist).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                        }
                    }
                    Text(track.title).font(.system(size: 28, weight: .bold)).foregroundStyle(.white).lineLimit(2)
                    FollowedByText(artist: track.artist)
                }
                Spacer()
                Button { Task { await LibraryState.shared.toggleLike(track) } } label: {
                    WebIcon(name: LibraryState.shared.isLiked(track) ? .heart : .heart_outline, size: 32).foregroundStyle(.white)
                }
            }.padding(18).padding(.bottom, 120)
        }
        .contentShape(Rectangle())
        .onTapGesture { player.playSingle(track) }
        .trackMenu(track)
    }

    private func load() async {
        loading = feed.isEmpty
        error = nil
        do {
            feed = try await API.shared.feed(userId: session.userId, section: "discover")
            if currentId == nil { currentId = feed.first?.id }
        } catch {
            if feed.isEmpty { self.error = error.localizedDescription }
        }
        loading = false
    }
}
