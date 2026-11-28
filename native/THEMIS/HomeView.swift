import SwiftUI

struct HomeView: View {
    @State private var session = Session.shared
    @State private var player = Player.shared
    @State private var shelves: [Shelf] = []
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
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("THEMIS")
                            .font(.system(size: 22, weight: .bold))
                            .tracking(0.5)
                            .foregroundStyle(Theme.text)
                        Text("for \(session.me?.displayName ?? "you")")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.dim)
                    }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .task { if shelves.isEmpty { await load() } }
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 26) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 12) {
                    RoundedRectangle(cornerRadius: 4).fill(Theme.surface)
                        .frame(width: 150, height: 18)
                        .padding(.horizontal, 18)
                    HStack(spacing: 14) {
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                                .fill(Theme.surface)
                                .frame(width: 148, height: 148)
                        }
                    }
                    .padding(.horizontal, 18)
                }
            }
        }
        .redacted(reason: .placeholder)
    }

    private func load() async {
        loading = shelves.isEmpty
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
        } catch APIError.unauthorized {
            session.signOut()
        } catch {
            self.error = error.localizedDescription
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
