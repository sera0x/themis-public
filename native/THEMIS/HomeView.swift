import SwiftUI

struct HomeView: View {
    @State private var session = Session.shared
    @State private var player = Player.shared
    @State private var shelves: [Shelf] = []

    // Web .hero at phone width: the "Personal radio" kicker pill, the
    // big title, the subtitle — and no ledger (the web hides .ledger
    // below 860px, so it never shows on a phone).
    private var heroSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(Theme.accent).frame(width: 5, height: 5)
                Text("PERSONAL RADIO")
                    .font(.system(size: 9.5, design: .monospaced))
                    .tracking(1.3)
                    .foregroundStyle(Theme.dim)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.white.opacity(0.02)))
            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
            Text("Home")
                .font(.system(size: 37, weight: .bold))
                .tracking(-2)
                .foregroundStyle(Theme.text)
            Text("Made from what you actually play.")
                .font(.system(size: 15))
                .foregroundStyle(Theme.dim)
        }
        .padding(.horizontal, 16)
    }

    // Web .card: flex 0 0 43%, max 184px.
    private var cardWidth: CGFloat { min((UIScreen.main.bounds.width - 32) * 0.43, 184) }
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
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
                                        .font(.system(size: 18, weight: .bold))
                                        .tracking(-0.7)
                                        .foregroundStyle(Theme.text)
                                    Spacer()
                                    if let subtitle = shelf.subtitle, !subtitle.isEmpty {
                                        Text(subtitle)
                                            .font(.system(size: 13))
                                            .foregroundStyle(Theme.dim)
                                    }
                                }
                                .padding(.horizontal, 16)

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 13) {
                                        ForEach(Array(shelf.items.enumerated()), id: \.element.id) { offset, track in
                                            TrackCard(track: track, width: cardWidth) {
                                                if shelf.id == "jump_back_in" {
                                                    // Jump Back In is one song, not the whole
                                                    // shelf as a queue.
                                                    player.playSingle(track)
                                                } else {
                                                    player.play(shelf.items, startAt: offset)
                                                }
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 14)
            }
            .screenBackground()
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await load() }
            .contentMargins(.top, 58, for: .scrollContent)
            .contentMargins(.bottom, 145, for: .scrollContent)
            // The floating glass bar is the header on every tab now; a system
            // navigation bar here just cost vertical space and repeated the
            // brand.
            .toolbar(.hidden, for: .navigationBar)
        }
        .task { if shelves.isEmpty { await load() } }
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
        .padding(.horizontal, 16)
    }
}
