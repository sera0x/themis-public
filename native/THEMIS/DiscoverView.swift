import SwiftUI

/// Discover, the way the web does it: a feed shaped by what you play here,
/// plus the Daily Mix and a genre browse.
struct DiscoverView: View {
    @State private var session = Session.shared
    @State private var player = Player.shared
    @State private var nav = Navigation.shared
    @State private var feed: [Track] = []
    @State private var dailyMix: [Track] = []
    @State private var genres: [String] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Discover")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(Theme.text)
                        Text("From the catalogue · shaped by what you play here")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.dim)
                    }
                    .padding(.horizontal, 18)

                    if !dailyMix.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Daily mix")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 18)
                            Button {
                                player.play(dailyMix)
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 12)
                                            .fill(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing))
                                            .frame(width: 56, height: 56)
                                        WebIcon(name: .play24, size: 26)
                                            .foregroundStyle(.white)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Daily mix")
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(Theme.text)
                                        Text("\(dailyMix.count) tracks · made for you today")
                                            .font(.system(size: 13))
                                            .foregroundStyle(Theme.dim)
                                    }
                                    Spacer()
                                    WebIcon(name: .play24, size: 22)
                                        .foregroundStyle(Theme.text)
                                }
                                .padding(12)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius))
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 18)
                        }
                    }

                    if !genres.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Browse genres")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 18)
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                                ForEach(genres, id: \.self) { genre in
                                    Button {
                                        nav.query = genre
                                        nav.tab = .search
                                    } label: {
                                        Text(genre)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(Theme.text)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(14)
                                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 18)
                        }
                    }

                    if loading {
                        SkeletonTracks(count: 6)
                            .padding(.horizontal, 18)
                    } else if let error {
                        ErrorNote(message: error) { Task { await load() } }
                            .padding(.horizontal, 18)
                    } else if !feed.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("For you")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 18)
                            ForEach(Array(feed.enumerated()), id: \.element.id) { index, track in
                                DiscoverRow(track: track) {
                                    player.play(feed, startAt: index)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 12)
            }
            .screenBackground()
            .scrollDismissesKeyboard(.interactively)
            .contentMargins(.top, 58, for: .scrollContent)
            .contentMargins(.bottom, 145, for: .scrollContent)
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await load() }
        }
        .task { await load() }
    }

    private func load() async {
        loading = feed.isEmpty && dailyMix.isEmpty
        error = nil
        do {
            async let f = API.shared.feed(userId: session.userId, section: "discover")
            async let m = API.shared.feed(userId: session.userId, section: "daily-mix")
            async let g = API.shared.genres()
            feed = try await f
            dailyMix = try await m
            genres = try await g
        } catch {
            if feed.isEmpty { self.error = error.localizedDescription }
        }
        loading = false
    }
}

private struct DiscoverRow: View {
    let track: Track
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                AsyncImage(url: track.artURL(size: 160)) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        RoundedRectangle(cornerRadius: 8).fill(Theme.surfaceHi)
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                }
                Spacer()
                WebIcon(name: .play24, size: 18)
                    .foregroundStyle(Theme.dim)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
