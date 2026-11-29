import SwiftUI

struct HomeView: View {
    @State private var session = Session.shared
    @State private var player = Player.shared
    @State private var shelves: [Shelf] = []
    @State private var stats: FeedStats?

    private var heroSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Home")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Theme.text)
            Text("Made from what you actually play.")
                .font(.system(size: 14))
                .foregroundStyle(Theme.dim)
            if let stats {
                VStack(spacing: 0) {
                    ledgerRow("Tracks", "\(stats.tracks)")
                    ledgerRow("Plays", "\(stats.plays)")
                    ledgerRow("Artists", "\(stats.artists)")
                    ledgerRow("Updated", "hourly")
                }
                .padding(12)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius))
            }
        }
        .padding(.horizontal, 18)
    }

    private func ledgerRow(_ key: String, _ value: String) -> some View {
        HStack {
            Text(key)
                .font(.system(size: 13))
                .foregroundStyle(Theme.dim)
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text)
        }
        .padding(.vertical, 3)
    }
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    if loading {
                        skeleton
                    } else if let error {
                        ErrorNote(message: error) { Task { await load() } }
                    } else {
                        heroSection
                        ForEach(shelves) { shelf in
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(shelf.title)
                                        .font(.system(size: 19, weight: .semibold))
                                        .foregroundStyle(Theme.text)
                                    Spacer()
                                    if let subtitle = shelf.subtitle, !subtitle.isEmpty {
                                        Text(subtitle)
                                            .font(.system(size: 12))
                                            .foregroundStyle(Theme.dim)
                                    }
                                }
                                .padding(.horizontal, 18)

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 14) {
                                        ForEach(Array(shelf.items.enumerated()), id: \.element.id) { offset, track in
                                            TrackCard(track: track) {
                                                player.play(shelf.items, startAt: offset)
                                            }
                                            .contextMenu { TrackMenu(track: track) }
                                        }
                                    }
                                    .padding(.horizontal, 18)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 14)
            }
            .screenBackground()
            .refreshable { await load() }
            .contentMargins(.top, 58, for: .scrollContent)
            // The floating glass bar is the header on every tab now; a system
            // navigation bar here just cost vertical space and repeated the
            // brand.
            .toolbar(.hidden, for: .navigationBar)
        }
        .task { if shelves.isEmpty { await load() } }
        .task { if stats == nil { stats = try? await API.shared.homeStats() } }
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 26) {
            ForEach(0..<3, id: \.self) { _ in
                SkeletonShelf()
            }
        }
    }

    private func load() async {
        // Show the last shelves at once (the web keeps its last home in
        // memory); the network refreshes them in the background.
        if shelves.isEmpty,
           let data = UserDefaults.standard.data(forKey: "themis.cachedShelves"),
           let cached = try? JSONDecoder().decode([Shelf].self, from: data),
           !cached.isEmpty {
            shelves = cached
            loading = false
        } else {
            loading = shelves.isEmpty
        }
        error = nil
        do {
            var loaded = try await API.shared.home(userId: session.userId)
            if loaded.isEmpty {
                // A brand-new account has no shelves yet: the ranked feed is
                // still a real answer, so show that rather than an empty page.
                let items = try await API.shared.feed(userId: session.userId, section: "home")
                if !items.isEmpty {
                    loaded = [Shelf(id: "feed", title: "For you", subtitle: nil, items: items)]
                }
            }
            shelves = loaded
            if let data = try? JSONEncoder().encode(loaded) {
                UserDefaults.standard.set(data, forKey: "themis.cachedShelves")
            }
        } catch APIError.unauthorized {
            session.signOut()
        } catch {
            if shelves.isEmpty { self.error = error.localizedDescription }
        }
        loading = false
    }
}

struct ErrorNote: View {
    let message: String
    var retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Could not load")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.text)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Theme.dim)
            Button("Try again", action: retry)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.accent)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .padding(.horizontal, 18)
    }
}
