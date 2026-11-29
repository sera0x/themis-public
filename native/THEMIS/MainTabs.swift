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
                    .tabItem { Label { Text("Home") } icon: { WebIcon(name: .home_outline, size: 20) } }
                    .tag(Navigation.Tab.home)
                DiscoverView()
                    .tabItem { Label { Text("Discover") } icon: { WebIcon(name: .compass_outline, size: 20) } }
                    .tag(Navigation.Tab.discover)
                SearchView()
                    .tabItem { Label { Text("Search") } icon: { WebIcon(name: .search_outline, size: 20) } }
                    .tag(Navigation.Tab.search)
                LibraryView()
                    .tabItem { Label { Text("Library") } icon: { WebIcon(name: .library_outline, size: 20) } }
                    .tag(Navigation.Tab.library)
                ProfileView()
                    .tabItem { Label { Text("You") } icon: { WebIcon(name: .person_outline, size: 20) } }
                    .tag(Navigation.Tab.you)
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

/// The web bar (#bar), rebuilt for the phone: art + title/artist + Like,
/// the same 5 controls, seek with cur/dur, Lyrics + Queue pills, mute +
/// volume, hairline progress. The old mini player had Play + Next only.
struct MiniPlayer: View {
    @State private var player = Player.shared
    @State private var library = LibraryState.shared
    var onOpen: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: onOpen) {
                    HStack(spacing: 10) {
                        Artwork(url: player.current?.artURL(size: 240))
                            .frame(width: 44, height: 44)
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
                    }
                }
                .buttonStyle(.plain)
                Button {
                    if let t = player.current { Task { await library.toggleLike(t) } }
                } label: {
                    WebIcon(name: player.current.map { library.isLiked($0) } == true ? .heart : .heart_outline, size: 19)
                        .foregroundStyle(player.current.map { library.isLiked($0) } == true ? Theme.accent : .white)
                        .frame(width: 30, height: 40)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 2)
                Button { player.toggleShuffle() } label: {
                    WebIcon(name: .shuffle24, size: 17)
                        .foregroundStyle(player.isShuffled ? Theme.accent : .white)
                        .frame(width: 28, height: 40)
                }
                .buttonStyle(.plain)
                Button { player.previous() } label: {
                    WebIcon(name: .prev24, size: 19)
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 40)
                }
                .buttonStyle(.plain)
                Button { player.toggle() } label: {
                    WebIcon(name: player.isPlaying ? .pause24 : .play24, size: 20)
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 40)
                }
                .buttonStyle(.plain)
                Button { player.next() } label: {
                    WebIcon(name: .next24, size: 19)
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 40)
                }
                .buttonStyle(.plain)
                Button { player.toggleRepeat() } label: {
                    ZStack(alignment: .bottom) {
                        WebIcon(name: .repeat24, size: 17)
                            .foregroundStyle(player.repeatMode == .off ? .white : Theme.accent)
                        if player.repeatMode == .one {
                            Text("1").font(.system(size: 7, weight: .bold)).foregroundStyle(Theme.accent).offset(y: 6)
                        } else if player.repeatMode == .all {
                            Circle().fill(Theme.accent).frame(width: 3.5, height: 3.5).offset(y: 6)
                        }
                    }
                    .frame(width: 28, height: 40)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            HStack(spacing: 8) {
                Text(TrackRow.clock(player.position))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(Theme.dim)
                GeometryReader { geo in
                    let total = max(player.duration, 1)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.16)).frame(height: 3)
                        Capsule().fill(Color.white)
                            .frame(width: geo.size.width * min(1, player.position / total), height: 3)
                    }
                    .frame(height: 16)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { g in
                                let r = min(1, max(0, g.location.x / geo.size.width))
                                player.seek(r * total)
                            }
                    )
                }
                .frame(height: 16)
                Text(TrackRow.clock(player.duration))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(Theme.dim)
                Button { player.presentLyrics = true; onOpen() } label: {
                    HStack(spacing: 4) {
                        WebIcon(name: .reorder_three_outline, size: 15)
                        Text("Lyrics").font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Color.white.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                Button { player.presentQueue = true; onOpen() } label: {
                    HStack(spacing: 4) {
                        WebIcon(name: .list_outline, size: 15)
                        Text("Queue").font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Color.white.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                Button { player.setVolume(player.volume == 0 ? 0.8 : 0) } label: {
                    WebIcon(name: .mute24, size: 17)
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 28)
                }
                .buttonStyle(.plain)
                Slider(value: Binding(get: { player.volume }, set: { player.setVolume($0) }), in: 0...1)
                    .frame(width: 50)
                    .tint(.white)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.glassTint)
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .stroke(Theme.glassLine, lineWidth: 1)
        )
        .overlay(alignment: .bottom) {
            GeometryReader { geo in
                Rectangle()
                    .fill(Color.white.opacity(0.46))
                    .frame(width: geo.size.width * player.progress, height: 2)
            }
            .frame(height: 2)
            .padding(.horizontal, 12)
            .padding(.bottom, 1)
        }
        .shadow(color: .black.opacity(0.45), radius: 18, y: 6)
    }
}
