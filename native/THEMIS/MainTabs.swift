import SwiftUI

struct MainTabs: View {
    @State private var player = Player.shared
    @State private var tab: Tab = .home
    @State private var showNowPlaying = false
    @State private var actions = ActionCenter.shared
    @State private var library = LibraryState.shared
    @Environment(\.scenePhase) private var scenePhase

    enum Tab: Hashable { case home, search, library }

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $tab) {
                HomeView()
                    .tabItem { Label("Home", systemImage: "house.fill") }
                    .tag(Tab.home)
                SearchView()
                    .tabItem { Label("Search", systemImage: "magnifyingglass") }
                    .tag(Tab.search)
                LibraryView()
                    .tabItem { Label("Library", systemImage: "square.stack.3d.up.fill") }
                    .tag(Tab.library)
            }
            .sheet(item: Binding(get: { actions.artist.map(ArtistRef.init) },
                                 set: { actions.artist = $0?.name })) { ref in
                NavigationStack {
                    ArtistView(name: ref.name)
                }
                .preferredColorScheme(.dark)
            }

            if player.hasTrack {
                MiniPlayer { showNowPlaying = true }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 54)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .fullScreenCover(isPresented: $showNowPlaying) {
            NowPlayingView()
        }
        .animation(.easeOut(duration: 0.22), value: player.hasTrack)
        .onOpenURL { url in
            if url.scheme == "themis", url.host == "nowplaying" { showNowPlaying = true }
        }
        .task { await library.refresh() }
        .onChange(of: scenePhase) { _, phase in
            // Back from Instagram, a call or the lock screen: if the session
            // was taken away, this is the moment it is free again.
            if phase == .active { player.resumeIfInterrupted() }
        }
        .sheet(item: Binding(get: { actions.track }, set: { actions.track = $0 })) { track in
            TrackActionSheet(track: track)
        }
    }
}

/// The bar that proves the app is playing something while you browse.
struct MiniPlayer: View {
    @State private var player = Player.shared
    var onOpen: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 11) {
                Artwork(url: player.current?.artURL(size: 240))
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(player.current?.title ?? "")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text(player.current?.artist ?? "")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Button {
                    player.toggle()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
        }
        .frame(height: 58)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(Theme.surfaceHi)
        )
        .overlay(alignment: .bottom) {
            GeometryReader { geo in
                Rectangle()
                    .fill(Color.white.opacity(0.9))
                    .frame(width: geo.size.width * player.progress, height: 1.5)
            }
            .frame(height: 1.5)
            .padding(.horizontal, 10)
            .padding(.bottom, 1)
        }
        .shadow(color: .black.opacity(0.45), radius: 18, y: 6)
    }
}
