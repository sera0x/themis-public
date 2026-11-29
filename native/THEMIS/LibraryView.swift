import SwiftUI

struct LibraryView: View {
    @State private var session = Session.shared
    @State private var payload: LibraryPayload?
    @State private var loading = true
    @State private var error: String?
    @State private var section: Section = .playlists
    @State private var nav = Navigation.shared
    @State private var showTaste = false
    @State private var showJoin = false
    @State private var showArtist = false
    @State private var showTransfer = false
    @State private var opened: PlaylistSummary?
    @State private var notice: String?

    private var allPlaylists: [PlaylistSummary] {
        var seen = Set<String>()
        return ((payload?.playlists ?? []) + (payload?.shared ?? []))
            .filter { seen.insert($0.id).inserted }
    }

    enum Section: String, CaseIterable { case playlists = "Playlists", liked = "Liked", artists = "Artists" }

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    libraryActions

                    if let notice {
                        InAppNotice(text: notice)
                            .padding(.horizontal, 18)
                    }

                    Picker("", selection: $section) {
                        ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 18)

                    switch section {
                    case .playlists: playlistsGrid
                    case .liked: likedSection
                    case .artists: artistsSection
                    }
                }
                .padding(.vertical, 12)
            }
            .screenBackground()
            .refreshable { await load() }
            .contentMargins(.top, 58, for: .scrollContent)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $opened) { playlist in
                PlaylistView(playlistId: playlist.id, fallbackName: playlist.name)
            }
            .navigationDestination(isPresented: $showTransfer) {
                ImportPlaylistsView { bump() }
            }
            .sheet(isPresented: $showTaste) {
                TasteMatchView { bump() }
            }
            .sheet(isPresented: $showJoin) {
                CollabJoinView { playlist in
                    bump()
                    opened = playlist
                }
            }
            .sheet(isPresented: $showArtist) {
                ArtistMixView { playlist in
                    bump()
                    opened = playlist
                }
            }
        }
        .task { if payload == nil { await load() } }
        .onChange(of: nav.libraryVersion) { _, _ in
            Task { await load() }
        }
    }

    private var libraryActions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                actionCard("Join a playlist", icon: "person.badge.plus") { showJoin = true }
                actionCard("Artist playlist", icon: "wand.and.stars") { showArtist = true }
                actionCard("Transfer music", icon: "arrow.triangle.2.circlepath") {
                    showTransfer = true
                }
            }
            .padding(.horizontal, 18)
        }
    }

    private func actionCard(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(Theme.surface, in: Capsule())
            .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func bump() {
        notice = "Your library is up to date."
        Task { await load() }
    }

    // MARK: - Sections

    @ViewBuilder
    private var playlistsGrid: some View {
        if loading {
            SkeletonGrid(count: 6)
        } else if let error {
            ErrorNote(message: error) { Task { await load() } }
        } else {
            // Taste Match is always first in the grid, even with no
            // playlists yet, so it is never hidden by an empty library.
            LazyVGrid(columns: columns, spacing: 18) {
                // Spotify-style: Taste Match lives in the Playlists grid as
                // a card, not in Settings and not as a pill above the grid.
                Button { showTaste = true } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                            .fill(LinearGradient(colors: [Theme.accent, Theme.accent.opacity(0.62)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(
                                Image(systemName: "person.2.wave.2")
                                    .font(.system(size: 30))
                                    .foregroundStyle(Theme.bg)
                            )
                        Text("Taste match")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Text("Compare with a friend")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.dim)
                    }
                }
                .buttonStyle(.plain)
                ForEach(allPlaylists) { playlist in
                    NavigationLink {
                        PlaylistView(playlistId: playlist.id, fallbackName: playlist.name)
                    } label: {
                        PlaylistTile(playlist: playlist)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
        }
    }

    @ViewBuilder
    private var likedSection: some View {
        if let liked = payload?.liked {
            NavigationLink {
                PlaylistView(playlistId: liked.id, fallbackName: liked.name, isLiked: true)
            } label: {
                LikedHero(playlist: liked)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18)
        } else if loading {
            SkeletonBlock(height: 108, radius: Theme.cardRadius, fill: Theme.surface)
                .padding(.horizontal, 18)
                .shimmer()
        } else {
            empty("Nothing liked yet")
        }
    }

    @ViewBuilder
    private var artistsSection: some View {
        let follows = payload?.follows ?? []
        if follows.isEmpty {
            empty("No followed artists")
        } else {
            VStack(spacing: 0) {
                ForEach(follows, id: \.self) { name in
                    NavigationLink {
                        ArtistView(name: name)
                    } label: {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(Theme.surfaceHi)
                                .frame(width: 42, height: 42)
                                .overlay(
                                    Text(String(name.prefix(1)).uppercased())
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(Theme.text)
                                )
                            Text(name)
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.dim)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(Theme.hairline).padding(.leading, 72)
                }
            }
        }
    }

    private func empty(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 14))
            .foregroundStyle(Theme.dim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 24)
    }

    private func load() async {
        loading = payload == nil
        error = nil
        do {
            payload = try await API.shared.library()
        } catch APIError.unauthorized {
            session.signOut()
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

struct PlaylistTile: View {
    let playlist: PlaylistSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PlaylistArt(cover: playlist.cover, preset: playlist.preset, symbol: "square.stack")
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if playlist.collab {
                        Image(systemName: "person.2.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(.black.opacity(0.55), in: Circle())
                            .padding(7)
                    }
                }
            Text(playlist.name)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            Text("\(playlist.count) songs")
                .font(.system(size: 12))
                .foregroundStyle(Theme.dim)
        }
    }
}

/// Liked Songs gets the one non-photographic treatment in the app: a white
/// gradient plate with the heart, so it reads as a system collection, not a
/// playlist with no cover.
struct LikedHero: View {
    let playlist: PlaylistSummary

    var body: some View {
        HStack(spacing: 16) {
            RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .fill(LinearGradient(colors: [Theme.accent, Theme.accent.opacity(0.62)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 84, height: 84)
                .overlay(
                    Image(systemName: "heart.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(Theme.bg)
                )
            VStack(alignment: .leading, spacing: 4) {
                Text(playlist.name)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text("\(playlist.count) songs")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.dim)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.dim)
        }
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}
