import SwiftUI

struct LibraryView: View {
    @State private var session = Session.shared
    @State private var payload: LibraryPayload?
    @State private var loading = true
    @State private var error: String?
    @State private var section: Section = .playlists
    @State private var showSettings = false

    enum Section: String, CaseIterable { case playlists = "Playlists", liked = "Liked", artists = "Artists" }

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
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
            .navigationTitle("Library")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "person.crop.circle")
                            .foregroundStyle(Theme.text)
                    }
                    .accessibilityLabel("Account and settings")
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .task { if payload == nil { await load() } }
        .sheet(isPresented: $showSettings) {
            SettingsView(onLibraryChanged: { Task { await load() } })
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var playlistsGrid: some View {
        if loading {
            SkeletonGrid(count: 6)
        } else if let error {
            ErrorNote(message: error) { Task { await load() } }
        } else if let list = payload?.playlists, !list.isEmpty {
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(list) { playlist in
                    NavigationLink {
                        PlaylistView(playlistId: playlist.id, fallbackName: playlist.name)
                    } label: {
                        PlaylistTile(playlist: playlist)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
        } else {
            empty("No playlists yet")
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
            ZStack {
                Theme.surfaceHi
                if let cover = playlist.cover, let url = URL(string: cover) {
                    Artwork(url: url)
                } else {
                    Image(systemName: "square.stack")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.dim)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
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
