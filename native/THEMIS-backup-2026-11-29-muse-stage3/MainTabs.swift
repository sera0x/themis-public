import SwiftUI

struct MainTabs: View {
    @State private var player = Player.shared
    @State private var nav = Navigation.shared
    @State private var showNowPlaying = false
    @State private var actions = ActionCenter.shared
    @State private var library = LibraryState.shared
    @State private var tasteCode: SocialCode?
    @State private var collabCode: SocialCode?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $nav.tab) {
                HomeView()
                    .tabItem { Label("Home", systemImage: "house.fill") }
                    .tag(Navigation.Tab.home)
                SearchView()
                    .tabItem { Label("Search", systemImage: "magnifyingglass") }
                    .tag(Navigation.Tab.search)
                LibraryView()
                    .tabItem { Label("Library", systemImage: "square.stack.3d.up.fill") }
                    .tag(Navigation.Tab.library)
            }

            // The web's floating glass bar: it covers the page rather than
            // pushing it down, and every tab shares the same search text.
            TopScrim()

            VStack(spacing: 0) {
                GlassTopBar()
                    .padding(.top, 4)
                Spacer(minLength: 0)
            }

            if player.hasTrack {
                MiniPlayer { showNowPlaying = true }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 54)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .sheet(item: Binding(get: { actions.artist.map(ArtistRef.init) },
                             set: { actions.artist = $0?.name })) { ref in
            NavigationStack {
                ArtistView(name: ref.name)
            }
            .preferredColorScheme(.dark)
        }
        .fullScreenCover(isPresented: $showNowPlaying) {
            NowPlayingView()
        }
        .animation(.easeOut(duration: 0.22), value: player.hasTrack)
        .onOpenURL { url in
            guard url.scheme == "themis" else { return }
            let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "c" }?.value ?? ""
            switch url.host {
            case "nowplaying":
                showNowPlaying = true
            case "taste":
                if !code.isEmpty { tasteCode = SocialCode(value: code) }
            case "collab":
                if !code.isEmpty { collabCode = SocialCode(value: code) }
            default:
                break
            }
        }
        .sheet(item: $tasteCode) { ref in
            TasteMatchView(initialCode: ref.value)
                .preferredColorScheme(.dark)
        }
        .sheet(item: $collabCode) { ref in
            CollabJoinView(initialCode: ref.value) { playlist in
                nav.libraryVersion += 1
                nav.tab = .library
                nav.query = ""
                _ = playlist
            }
            .preferredColorScheme(.dark)
        }
        .task { await library.refresh() }
        .onChange(of: scenePhase) { _, phase in
            // Back from Instagram, a call or the lock screen: if the session
            // was taken away, this is the moment it is free again.
            if phase == .active { player.resumeIfInterrupted() }
        }
        .onChange(of: nav.showSettings) { _, showing in
            if !showing { nav.libraryVersion += 1 }
        }
        .sheet(isPresented: $nav.showSettings) {
            SettingsView(onLibraryChanged: { nav.libraryVersion += 1 })
                .preferredColorScheme(.dark)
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
                Button { player.previous() } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 40)
                }
                .buttonStyle(.plain)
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
                Button { player.toggleShuffle() } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(player.isShuffled ? Theme.accent : .white)
                        .frame(width: 30, height: 40)
                }
                .buttonStyle(.plain)
                Button { player.toggleRepeat() } label: {
                    Image(systemName: "repeat")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(player.repeatMode == .off ? .white : Theme.accent)
                        .frame(width: 30, height: 40)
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
