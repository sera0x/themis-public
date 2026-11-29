import SwiftUI

/// Your profile, the way the web does it: avatar, Recap card, stats, top
/// artists, following, listening history, sign out.
struct ProfileView: View {
    @State private var session = Session.shared
    @State private var player = Player.shared
    @State private var wrapped: WrappedPayload?
    @State private var history: [HistoryDay] = []
    @State private var follows: [FollowSummary] = []
    @State private var showRecap = false
    @State private var loading = true

    private var displayName: String { session.me?.displayName ?? session.me?.username ?? "Listener" }
    private var initial: String { String(displayName.prefix(1)).uppercased() }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle().fill(Theme.surfaceHi).frame(width: 64, height: 64)
                            Text(initial)
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(Theme.text)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(displayName)
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(Theme.text)
                            Text("signed in")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.dim)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 18)

                    Button { showRecap = true } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your year in music")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.75))
                            Text("Recap")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(.white)
                            HStack {
                                Text("Top artists, tracks, genres and minutes")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.white.opacity(0.85))
                                Spacer()
                                WebIcon(name: .chevron_forward, size: 16)
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LinearGradient(colors: [.orange, .pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: Theme.radius))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 18)

                    if let wrapped {
                        HStack(spacing: 0) {
                            statCell(value: "\(wrapped.plays)", label: "Plays")
                            statCell(value: "\(wrapped.minutes)", label: "Minutes")
                            statCell(value: "\(wrapped.uniqueArtists)", label: "Artists")
                            statCell(value: "\(wrapped.uniqueTracks)", label: "Tracks")
                        }
                        .padding(.horizontal, 18)
                    }

                    if let wrapped, !wrapped.topArtists.isEmpty {
                        sectionTitle("Top artists")
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(wrapped.topArtists, id: \.name) { artist in
                                    Button {
                                        ActionCenter.shared.openArtist(artist.name)
                                    } label: {
                                        VStack(spacing: 6) {
                                            AsyncImage(url: URL(string: artist.thumbnail ?? "")) { phase in
                                                if let image = phase.image {
                                                    image.resizable().scaledToFill()
                                                } else {
                                                    Circle().fill(Theme.surfaceHi)
                                                }
                                            }
                                            .frame(width: 64, height: 64)
                                            .clipShape(Circle())
                                            Text(artist.name)
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundStyle(Theme.text)
                                                .lineLimit(1)
                                                .frame(width: 72)
                                            Text("\(artist.plays) plays")
                                                .font(.system(size: 11))
                                                .foregroundStyle(Theme.dim)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 18)
                        }
                    }

                    if !follows.isEmpty {
                        sectionTitle("Following")
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(follows, id: \.name) { follow in
                                    Button {
                                        ActionCenter.shared.openArtist(follow.name)
                                    } label: {
                                        Text(follow.name)
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundStyle(Theme.text)
                                            .padding(.horizontal, 14)
                                            .frame(height: 36)
                                            .background(Theme.surface, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 18)
                        }
                    }

                    if !history.isEmpty {
                        sectionTitle("Listening history")
                        ForEach(history.prefix(3), id: \.date) { day in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(day.date)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.dim)
                                    .padding(.horizontal, 18)
                                ForEach(day.tracks.prefix(4), id: \.track.id) { entry in
                                    Button {
                                        player.play([entry.track])
                                    } label: {
                                        HStack(spacing: 12) {
                                            AsyncImage(url: entry.track.artURL(size: 160)) { phase in
                                                if let image = phase.image {
                                                    image.resizable().scaledToFill()
                                                } else {
                                                    RoundedRectangle(cornerRadius: 8).fill(Theme.surfaceHi)
                                                }
                                            }
                                            .frame(width: 44, height: 44)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(entry.track.title)
                                                    .font(.system(size: 15, weight: .medium))
                                                    .foregroundStyle(Theme.text)
                                                    .lineLimit(1)
                                                Text(entry.track.artist)
                                                    .font(.system(size: 13))
                                                    .foregroundStyle(Theme.dim)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                            Text(entry.plays > 1 ? "×\(entry.plays)" : "")
                                                .font(.system(size: 12))
                                                .foregroundStyle(Theme.dim)
                                        }
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 5)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    Button {
                        session.signOut()
                    } label: {
                        Text("Sign out")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 18)
                }
                .padding(.vertical, 12)
            }
            .screenBackground()
            .contentMargins(.top, 58, for: .scrollContent)
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await load() }
        }
        .task { await load() }
        .sheet(isPresented: $showRecap) {
            RecapView(wrapped: wrapped)
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 18)
    }

    private func statCell(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.text)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Theme.dim)
        }
        .frame(maxWidth: .infinity)
    }

    private func load() async {
        loading = true
        async let w = API.shared.wrapped()
        async let h = API.shared.history()
        async let l = API.shared.library()
        wrapped = try? await w
        history = (try? await h) ?? []
        follows = (try? await l)?.follows ?? []
        loading = false
    }
}

/// Wrapped-style recap, built from this listener's own plays.
struct RecapView: View {
    let wrapped: WrappedPayload?
    @State private var player = Player.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if let wrapped {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your year in music")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.dim)
                            Text("Recap")
                                .font(.system(size: 30, weight: .bold))
                                .foregroundStyle(Theme.text)
                            Text("\(wrapped.plays) plays · \(wrapped.minutes) minutes · \(wrapped.uniqueArtists) artists")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.dim)
                            if let busiest = wrapped.busiestDay {
                                Text("Busiest day: \(busiest.date) — \(busiest.plays) plays")
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.dim)
                            }
                        }
                        .padding(.horizontal, 18)

                        if !wrapped.topGenres.isEmpty {
                            Text("Top genres")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 18)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(wrapped.topGenres, id: \.label) { genre in
                                        Text("\(genre.label) · \(genre.plays)")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(Theme.text)
                                            .padding(.horizontal, 12)
                                            .frame(height: 32)
                                            .background(Theme.surface, in: Capsule())
                                    }
                                }
                                .padding(.horizontal, 18)
                            }
                        }

                        if !wrapped.topArtists.isEmpty {
                            Text("Top artists")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 18)
                            ForEach(Array(wrapped.topArtists.enumerated()), id: \.element.name) { index, artist in
                                Button {
                                    dismiss()
                                    ActionCenter.shared.openArtist(artist.name)
                                } label: {
                                    HStack(spacing: 12) {
                                        Text("\(index + 1)")
                                            .font(.system(size: 16, weight: .bold))
                                            .foregroundStyle(Theme.dim)
                                            .frame(width: 24)
                                        AsyncImage(url: URL(string: artist.thumbnail ?? "")) { phase in
                                            if let image = phase.image {
                                                image.resizable().scaledToFill()
                                            } else {
                                                Circle().fill(Theme.surfaceHi)
                                            }
                                        }
                                        .frame(width: 48, height: 48)
                                        .clipShape(Circle())
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(artist.name)
                                                .font(.system(size: 15, weight: .medium))
                                                .foregroundStyle(Theme.text)
                                            Text("\(artist.plays) plays · \(artist.minutes) min")
                                                .font(.system(size: 13))
                                                .foregroundStyle(Theme.dim)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 5)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if !wrapped.topTracks.isEmpty {
                            Text("Top tracks")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 18)
                            ForEach(Array(wrapped.topTracks.enumerated()), id: \.element.id) { index, track in
                                Button {
                                    player.play(wrapped.topTracks, startAt: index)
                                } label: {
                                    HStack(spacing: 12) {
                                        Text("\(index + 1)")
                                            .font(.system(size: 16, weight: .bold))
                                            .foregroundStyle(Theme.dim)
                                            .frame(width: 24)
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
                                    .padding(.vertical, 5)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else {
                        Text("No plays yet — listen a little and your Recap will build itself.")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.dim)
                            .padding(18)
                    }
                }
                .padding(.vertical, 12)
            }
            .screenBackground()
            .navigationTitle("Recap")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
