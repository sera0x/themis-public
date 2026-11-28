import SwiftUI

struct MainTabs: View {
    @State private var player = Player.shared
    @State private var tab: Tab = .home
    @State private var showNowPlaying = false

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
                        .foregroundStyle(Theme.text)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.text)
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
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.surfaceHi)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Theme.hairline, lineWidth: 1)
                )
        )
        .overlay(alignment: .bottom) {
            GeometryReader { geo in
                Rectangle()
                    .fill(Theme.accent.opacity(0.85))
                    .frame(width: geo.size.width * player.progress, height: 1.5)
            }
            .frame(height: 1.5)
            .padding(.horizontal, 10)
            .padding(.bottom, 1)
        }
        .shadow(color: .black.opacity(0.45), radius: 18, y: 6)
    }
}
