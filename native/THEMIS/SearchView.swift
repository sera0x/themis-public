import SwiftUI

struct SearchView: View {
    @State private var player = Player.shared
    @State private var query = ""
    @State private var results: [Track] = []
    @State private var similar: [Track] = []
    @State private var artistTracks: [Track] = []
    @State private var seed: Track?
    @State private var searching = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    private var artistName: String? {
        guard let name = seed?.artist, !name.isEmpty else { return nil }
        return name.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if searching && results.isEmpty {
                        SkeletonTracks(count: 8)
                            .padding(.top, 4)
                    } else if let error {
                        ErrorNote(message: error) { run(query) }
                    } else if results.isEmpty {
                        emptyState
                    } else {
                        if let seed, let artistName {
                            ArtistCard(name: artistName, artURL: seed.artURL(size: 480),
                                       count: artistTracks.count + 1)
                                .padding(.horizontal, 18)
                        }
                        section("Songs", tracks: results)
                        if !artistTracks.isEmpty, let artistName {
                            section("More from \(artistName)", tracks: artistTracks)
                        }
                        if !similar.isEmpty {
                            section("Because of this", tracks: similar)
                        }
                    }
                }
                .padding(.vertical, 10)
            }
            .screenBackground()
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Songs, artists, albums")
            .onChange(of: query) { _, newValue in schedule(newValue) }
            .onSubmit(of: .search) { run(query) }
            .navigationTitle("Search")
            .toolbarBackground(.hidden, for: .navigationBar)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(query.isEmpty ? "Search your library" : "Nothing found for “\(query)”")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.text)
            Text("Try an artist, a song or an album.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.dim)
        }
        .padding(.horizontal, 18)
        .padding(.top, 26)
    }

    @ViewBuilder
    private func section(_ title: String, tracks: [Track]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .tracking(1.1)
                .foregroundStyle(Theme.dim)
                .padding(.horizontal, 18)
                .padding(.bottom, 2)
            ForEach(tracks) { track in
                TrackRow(track: track,
                         playing: player.current?.id == track.id) {
                    start(track)
                }
                .padding(.horizontal, 18)
                Divider().overlay(Theme.hairline).padding(.leading, 78)
            }
        }
    }

    /// Tapping a search result plays that song, then continues with the
    /// recommender's radio for it. Queuing the result list itself made the
    /// next track whichever other song happened to share the words.
    private func start(_ track: Track) {
        player.playSingle(track)
    }

    private func schedule(_ text: String) {
        task?.cancel()
        error = nil
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            results = []
            similar = []
            artistTracks = []
            seed = nil
            searching = false
            return
        }
        task = Task {
            // One request per pause in typing, not one per keystroke.
            try? await Task.sleep(nanoseconds: 320_000_000)
            guard !Task.isCancelled else { return }
            await fetch(trimmed)
        }
    }

    private func run(_ text: String) {
        task?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        task = Task { await fetch(trimmed) }
    }

    private func fetch(_ text: String) async {
        searching = true
        defer { searching = false }
        do {
            let payload = try await API.shared.search(text)
            guard !Task.isCancelled else { return }
            results = payload.results
            similar = payload.similar
            artistTracks = payload.artistTracks
            seed = payload.seed
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The round artist result that sits above the song list, exactly where the web
/// player puts it. One tap opens the profile instead of leaving the search.
struct ArtistCard: View {
    let name: String
    let artURL: URL?
    let count: Int

    var body: some View {
        NavigationLink {
            ArtistView(name: name)
        } label: {
            HStack(spacing: 13) {
                ZStack {
                    Circle().fill(Theme.surfaceHi)
                    if let artURL {
                        Artwork(url: artURL)
                    } else {
                        Text(String(name.prefix(1)).uppercased())
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Theme.dim)
                    }
                }
                .frame(width: 56, height: 56)
                .clipShape(Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text(name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text("Artist · open profile" + (count > 1 ? " · \(count) songs" : ""))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.dim)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.dim)
            }
            .padding(12)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
