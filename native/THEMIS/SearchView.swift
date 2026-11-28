import SwiftUI

struct SearchView: View {
    @State private var player = Player.shared
    @State private var query = ""
    @State private var results: [Track] = []
    @State private var similar: [Track] = []
    @State private var searching = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if searching && results.isEmpty {
                        ProgressView().tint(Theme.accent).padding(.top, 40)
                    } else if let error {
                        ErrorNote(message: error) { run(query) }
                    } else if results.isEmpty {
                        Text(query.isEmpty ? "Search your library" : "Nothing found for “\(query)”")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.dim)
                            .padding(.horizontal, 18)
                            .padding(.top, 30)
                    } else {
                        section("Results", tracks: results)
                        if !similar.isEmpty {
                            section("Because of this", tracks: similar)
                        }
                    }
                }
                .padding(.vertical, 10)
            }
            .screenBackground()
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Songs, artists")
            .onChange(of: query) { _, newValue in schedule(newValue) }
            .onSubmit(of: .search) { run(query) }
            .navigationTitle("Search")
            .toolbarBackground(.hidden, for: .navigationBar)
        }
    }

    @ViewBuilder
    private func section(_ title: String, tracks: [Track]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .tracking(1.1)
                .foregroundStyle(Theme.dim)
                .padding(.horizontal, 18)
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
        guard let videoId = track.videoId else { return }
        let userId = Session.shared.userId
        Task {
            guard let radio = try? await API.shared.radio(seedVideoId: videoId, userId: userId) else { return }
            player.enqueueNext(radio)
        }
    }

    private func schedule(_ text: String) {
        task?.cancel()
        error = nil
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            results = []
            similar = []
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
        } catch {
            self.error = error.localizedDescription
        }
    }
}
