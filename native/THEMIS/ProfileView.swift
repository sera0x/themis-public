import SwiftUI

/// Your profile, the way the web does it: avatar, Recap card, stats
/// (Followers/Following counts open their lists; Following includes
/// followed artists), top artists, listening history, sign out.
struct ProfileView: View {
    @State private var session = Session.shared
    @State private var player = Player.shared
    @State private var wrapped: WrappedPayload?
    @State private var history: [HistoryDay] = []
    @State private var social: SocialProfile?
    @State private var gate = SocialGate.shared
    @Bindable private var nav = Navigation.shared
    @State private var showRecap = false
    @State private var loading = true

    static func cachedCount(_ key: String) -> Int? {
        let v = UserDefaults.standard.integer(forKey: "themis.profileCount.\(key)")
        return UserDefaults.standard.object(forKey: "themis.profileCount.\(key)") == nil ? nil : v
    }
    private var displayName: String { session.me?.displayName ?? session.me?.username ?? "Listener" }
    private var initial: String { String(displayName.prefix(1)).uppercased() }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if player.isPlaying, let track = player.current {
                        NowPlayingBubble(title: track.displayTitle, artist: track.displayArtist)
                            .padding(.horizontal, 16)
                            .transition(.opacity)
                    }
                    HStack(spacing: 14) {
                        // Bundle 185: avatar edit lives only in Settings.
                        ZStack {
                            Circle().fill(Theme.surfaceHi).frame(width: 64, height: 64)
                            if let pic = session.me?.picture, !pic.isEmpty,
                               let url = API.mediaURL(pic) {
                                Artwork(url: url)
                                .frame(width: 64, height: 64)
                                .clipShape(Circle())
                            } else {
                                Text(initial)
                                    .font(.system(size: 26, weight: .bold))
                                    .foregroundStyle(Theme.text)
                            }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(displayName)
                                .font(.system(size: 27, weight: .semibold))
                                .tracking(-1.1)
                                .foregroundStyle(Theme.text)
                            Text(verbatim: SocialGate.displayHandle(social: social?.handle, username: session.me?.username).map { "@\($0)" } ?? "SIGNED IN")
                                .font(.system(size: 9.5, design: .monospaced))
                                .tracking(1.3)
                                .foregroundStyle(Theme.dim)
                        }
                        Spacer()
                        // Bundle 187: Settings gear on You too --
                        // avatar -> You landed here with no way
                        // onward to Settings (nothing set
                        // showSettings). Plain icon, no disc.
                        Button { nav.showSettings = true } label: {
                            WebIcon(name: .settings_outline, size: 22)
                                .foregroundStyle(Theme.text)
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainHit())
                        .accessibilityIdentifier("profile-settings")
                        .accessibilityLabel("Settings")
                    }
                    .padding(.horizontal, 16)
                    HStack(spacing: 24) {
                        SocialStatLink(title: "Followers", count: social?.followersCount ?? Self.cachedCount("followers"),
                                       items: social?.followersList ?? [],
                                       emptyText: "No followers yet.",
                                       identifier: "profile-followers",
                                       handle: nil, isOwn: true,
                                       profileLoaded: social != nil)
                        SocialStatLink(title: "Following", count: social?.followingCount ?? Self.cachedCount("following"),
                                       items: social?.followingList ?? [],
                                       emptyText: "Not following anyone yet.",
                                       identifier: "profile-following",
                                       handle: nil, isOwn: true,
                                       profileLoaded: social != nil)
                    }.padding(.horizontal,16)
                    HStack(spacing: 10) {
                        // NOT NavigationLink(isActive:): the deprecated
                        // NavigationView-era link wraps its destination
                        // in a second navigation bar inside a
                        // NavigationStack (build 119 screenshot: two
                        // stacked back chevrons on Notifications, the
                        // only isActive link in the app). A Button +
                        // navigationDestination(isPresented:) below
                        // pushes once, one bar, one back. Banner taps
                        // still drive it via nav.showNotifications.
                        Button { nav.showNotifications = true } label: {
                            HStack(spacing: 6) {
                                Text("Notifications").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                                if MessageBadges.shared.totalBadge > 0 {
                                    Text(MessageBadges.shared.badgeText)
                                        .font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                                        .padding(.horizontal, 6).frame(height: 18)
                                        .background(Color.white, in: Capsule())
                                }
                            }
                            .padding(.horizontal, 16).frame(height: 38).background(Theme.surface, in: Capsule())
                        }
                        NavigationLink { RecsView() } label: {
                            Text("Recs").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                                .padding(.horizontal, 16).frame(height: 38).background(Theme.surface, in: Capsule())
                        }
                        NavigationLink { TasteMatchView() } label: {
                            Text("Taste match").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                                .padding(.horizontal, 16).frame(height: 38).background(Theme.surface, in: Capsule())
                        }
                        Spacer()
                    }.padding(.horizontal, 16)

                    Button { showRecap = true } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("YOUR DAY IN MUSIC")
                                .font(.system(size: 9, design: .monospaced))
                                .tracking(1.4)
                                .foregroundStyle(Theme.dim)
                            Text("Daily recap")
                                .font(.system(size: 26, weight: .bold))
                                .tracking(-0.8)
                                .foregroundStyle(.white)
                            HStack {
                                Text("Top artists, tracks, genres and minutes")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Theme.dim)
                                Spacer()
                                WebIcon(name: .chevron_forward, size: 14)
                                    .foregroundStyle(Theme.dim)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // Bundle 185 glass audit: gradient sheen is
                        // Glass only; Classic is flat #1a1a1a.
                        .background(LinearGradient(colors: Theme.glass
                            ? [Color.white.opacity(0.09), Color.white.opacity(0.02)]
                            : [Theme.surface, Theme.surface],
                            startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
                    }
                    .buttonStyle(PlainHit())
                    .padding(.horizontal, 16)

                    if let wrapped, !wrapped.topArtists.isEmpty {
                        sectionTitle("Top artists")
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(wrapped.topArtists, id: \.name) { artist in
                                    Button {
                                        ActionCenter.shared.openArtist(artist.name)
                                    } label: {
                                        VStack(spacing: 6) {
                                            Artwork(url: URL(string: artist.thumbnail ?? ""), fallbacks: artist.thumbnails.map { URL(string: $0) } + [API.artURL(src: artist.thumbnail ?? "", size: 160)], placeholderInitial: artist.name)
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
                                    .buttonStyle(PlainHit())
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }

                    if !history.isEmpty {
                        sectionTitle("Listening history")
                        ForEach(history.prefix(3), id: \.date) { day in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(day.date)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.dim)
                                    .padding(.horizontal, 16)
                                ForEach(day.tracks.prefix(4), id: \.track.id) { entry in
                                    Button {
                                        player.play([entry.track])
                                    } label: {
                                        HStack(spacing: 12) {
                                            Artwork(url: entry.track.artURL(size: 160), fallbacks: entry.track.artFallbacks)
                                            .frame(width: 44, height: 44)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(entry.track.title)
                                                    .font(.system(size: 14, weight: .semibold))
                                                    .foregroundStyle(Theme.text)
                                                    .lineLimit(1)
                                                Text(entry.track.artist)
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(Theme.dim)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                            Text(entry.plays > 1 ? "×\(entry.plays)" : "")
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(Theme.dim)
                                        }
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 5)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(PlainHit())
                                    .trackMenu(entry.track)
                                }
                            }
                        }
                    }

                    Button {
                        session.signOut()
                    } label: {
                        Text("SIGN OUT")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .tracking(1.5)
                            .foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
                    }
                    .buttonStyle(PlainHit())
                    .padding(.horizontal, 16)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
            }
            .screenBackground()
            .scrollDismissesKeyboard(.interactively)
            .contentMargins(.top, 58, for: .scrollContent)
            .contentMargins(.bottom, Theme.dockContentInset, for: .scrollContent)
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar) // root bar stays (hidden root = double bar on pushes, b124-128)
            // No root backHidden: build 126/127 shots proved it creates a second bar on pushes.
            .navigationDestination(isPresented: $nav.showNotifications) {
                NotificationsView()
            }
            .navigationDestination(isPresented: $nav.showRecents) {
                RecentsView()
            }
            .refreshable { await load() }
        }
        .task { await load() }
        .onAppear {
            Task { await gate.refresh() }
        }
        .sheet(isPresented: $showRecap) {
            // No sheet mini-player on Recap/Wrapped (Excel Dec25):
            // immersive stats sheet, and Recap has no bottom inset,
            // so the pill covered the last top-artist rows.
            RecapView(wrapped: wrapped)
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(Theme.dim)
            .padding(.horizontal, 16)
    }

    private func load() async {
        loading = true
        // Social first/concurrent: following used to wait behind
        // wrapped+history, so a tap on the cached count opened an
        // empty snapshot and flashed "This list is private."
        async let w = API.shared.wrapped(days: 1)
        async let h = API.shared.history()
        async let fetchedSocial = Self.fetchSocial()
        if let s = await fetchedSocial {
            social = s
            UserDefaults.standard.set(s.followersCount, forKey: "themis.profileCount.followers")
            UserDefaults.standard.set(s.followingCount, forKey: "themis.profileCount.following")
        }
        gate.apply(social)
        wrapped = try? await w
        history = (try? await h) ?? []
        loading = false
    }

    private static func fetchSocial() async -> SocialProfile? {
        // Counts must never sit as dashes: retry, keep last good.
        for attempt in 0..<3 {
            if let s = try? await API.shared.socialMe() { return s }
            if attempt < 2 { try? await Task.sleep(nanoseconds: 800_000_000) }
        }
        return nil
    }

}

/// A small badge chip for a Replay milestone.
private func milestoneChip(_ title: String, systemImage: String) -> some View {
    HStack(spacing: 5) {
        Image(systemName: systemImage)
            .font(.system(size: 11, weight: .semibold))
        Text(title)
            .font(.system(size: 12, weight: .semibold))
    }
    .foregroundStyle(Theme.text)
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background(Theme.surfaceHi, in: Capsule())
}

/// Wrapped-style recap, built from this listener's own plays.
/// Daily / weekly / yearly roundups, Airbuds-style: the same Wrapped
/// data, just a different window. The profile loads "today" by default.
enum RecapPeriod: Int, CaseIterable, Identifiable {
    case today = 1
    case week = 7
    case month = 30
    case year = 365

    var id: Int { rawValue }
    var label: String {
        switch self {
        case .today: return "Today"
        case .week: return "This Week"
        case .month: return "This Month"
        case .year: return "This Year"
        }
    }
    var subtitle: String {
        switch self {
        case .today: return "Your day in music"
        case .week: return "Your week in music"
        case .month: return "Your month in music"
        case .year: return "Your year in music"
        }
    }
}

struct RecapView: View {
    @State private var wrapped: WrappedPayload?
    @State private var loading = false
    @State private var loadFailed = false
    @State private var period: RecapPeriod = .today
    @State private var showStory = false
    @State private var player = Player.shared
    @Environment(\.dismiss) private var dismiss

    init(wrapped: WrappedPayload?) {
        _wrapped = State(initialValue: wrapped)
    }

    /// Fetch the Recap for the current period. A failed fetch leaves
    /// `wrapped` untouched (so a previous period's data stays visible)
    /// and surfaces a retry instead of the "No plays yet" empty state,
    /// which wrongly implies the user has never listened.
    private func loadRecap() async {
        loading = true
        loadFailed = false
        do {
            let fresh = try await API.shared.wrapped(days: period.rawValue)
            wrapped = fresh
        } catch {
            loadFailed = true
        }
        loading = false
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    // Airbuds-style roundups: today, this week, this year.
                    // Switching re-fetches the same /wrapped endpoint with
                    // a different window. A failed fetch keeps the data
                    // already on screen instead of blanking the recap.
                    Picker("Roundup", selection: $period) {
                        ForEach(RecapPeriod.allCases) { p in
                            Text(p.label).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .onChange(of: period) { _, _ in
                        Task { await loadRecap() }
                    }
                    .fullScreenCover(isPresented: $showStory) {
                        if let wrapped {
                            RecapStoryView(wrapped: wrapped, periodLabel: period.subtitle)
                        }
                    }
                    if let wrapped {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(period.subtitle)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.dim)
                            Text("Recap")
                                .font(.system(size: 30, weight: .bold))
                                .foregroundStyle(Theme.text)
                            Text("\(wrapped.plays) plays · \(wrapped.minutes) minutes · \(wrapped.uniqueArtists) artists")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.dim)
                            // MILESTONES -- badges for the month/year, the
                            // way Apple Music's Replay shows them. Only the
                            // ones earned are shown.
                            if wrapped.uniqueArtists >= 500 || wrapped.minutes >= 10000 {
                                HStack(spacing: 8) {
                                    if wrapped.uniqueArtists >= 500 {
                                        milestoneChip("500 Artists Played", systemImage: "person.3.fill")
                                    }
                                    if wrapped.minutes >= 10000 {
                                        milestoneChip("10,000 Minutes", systemImage: "clock.fill")
                                    }
                                }
                                .padding(.top, 6)
                            }
                            Button {
                                // The share preview overlay lives under
                                // this sheet, so dismiss first and render
                                // the card once the sheet is gone.
                                dismiss()
                                Task {
                                    try? await Task.sleep(nanoseconds: 400_000_000)
                                    ShareCenter.shared.shareWrapped(wrapped: wrapped)
                                }
                            } label: {
                                Label(period == .week ? "Share your week" : "Share your Wrapped", systemImage: "square.and.arrow.up")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Theme.text)
                                    .padding(.horizontal, 14)
                                    .frame(height: 40)
                                    .background(Theme.surface, in: Capsule())
                            }
                            .padding(.top, 10)
                            Button {
                                showStory = true
                            } label: {
                                Label("Play slideshow", systemImage: "play.circle.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 14)
                                    .frame(height: 40)
                                    .background(Color.white, in: Capsule())
                            }
                            if let busiest = wrapped.busiestDay {
                                Text("Busiest day: \(busiest.date) — \(busiest.plays) plays")
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.dim)
                            }
                        }
                        .padding(.horizontal, 16)

                        if !wrapped.topGenres.isEmpty {
                            Text("Top genres")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 16)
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
                                .padding(.horizontal, 16)
                            }
                        }

                        if !wrapped.topArtists.isEmpty {
                            Text("Top artists")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 16)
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
                                        Artwork(url: URL(string: artist.thumbnail ?? ""), fallbacks: artist.thumbnails.map { URL(string: $0) }, placeholderInitial: artist.name)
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
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 5)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(PlainHit())
                            }
                        }

                        if !wrapped.topTracks.isEmpty {
                            Text("Top tracks")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 16)
                            ForEach(Array(wrapped.topTracks.enumerated()), id: \.element.id) { index, track in
                                Button {
                                    player.play(wrapped.topTracks, startAt: index)
                                } label: {
                                    HStack(spacing: 12) {
                                        Text("\(index + 1)")
                                            .font(.system(size: 16, weight: .bold))
                                            .foregroundStyle(Theme.dim)
                                            .frame(width: 24)
                                        Artwork(url: track.artURL(size: 160))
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
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 5)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(PlainHit())
                                .trackMenu(track)
                            }
                        }
                    } else if loading {
                        HStack(spacing: 10) {
                            WavyLoader()
                                .tint(.white)
                            Text("Loading your Recap…")
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.dim)
                        }
                        .padding(18)
                    } else if loadFailed {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Couldn’t load your Recap — check your connection and try again.")
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.dim)
                            Button("Try again") {
                                Task { await loadRecap() }
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Theme.surfaceHi, in: Capsule())
                            .buttonStyle(.plain)
                        }
                        .padding(18)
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

/// Bundle 187 drawer Recents: full listening history (the profile
/// shows 3 days; this is all of it), tap plays, long-press menu.
struct RecentsView: View {
    @State private var history: [HistoryDay] = []
    @State private var player = Player.shared
    @State private var loading = true

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if loading {
                    Text("Loading…").font(.themis(14)).foregroundStyle(Theme.dim)
                        .padding(.horizontal, 16)
                } else if history.isEmpty {
                    Text("No plays yet — listen a little and your recents will build themselves.")
                        .font(.themis(14)).foregroundStyle(Theme.dim)
                        .padding(.horizontal, 16)
                }
                ForEach(history, id: \.date) { day in
                    Text(day.date).font(.themis(13, weight: .semibold))
                        .foregroundStyle(Theme.dim).padding(.horizontal, 16)
                    ForEach(day.tracks, id: \.track.id) { entry in
                        Button { player.play([entry.track]) } label: {
                            HStack(spacing: 12) {
                                Artwork(url: entry.track.artURL(size: 160),
                                        fallbacks: entry.track.artFallbacks)
                                    .frame(width: 44, height: 44)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ShareCenter.cleanShareTitle(entry.track.title))
                                        .font(.themis(14, weight: .semibold))
                                        .foregroundStyle(Theme.text).lineLimit(1)
                                    Text(entry.track.artist).font(.themis(12))
                                        .foregroundStyle(Theme.dim).lineLimit(1)
                                }
                                Spacer()
                                if entry.plays > 1 {
                                    Text("×\(entry.plays)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(Theme.dim)
                                }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainHit())
                        .trackMenu(entry.track)
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .screenBackground()
        .navigationTitle("Recents").navigationBarTitleDisplayMode(.inline)
        .pushedDetailChrome()
        .task {
            history = (try? await API.shared.history()) ?? []
            loading = false
        }
    }
}
