import SwiftUI

struct HomeView: View {
    @State private var session = Session.shared
    @State private var player = Player.shared
    @State private var nav = Navigation.shared
    @State private var shelves: [Shelf] = []
    /// The shared Home charts (three rows + Discover badge).
    @State private var trending = TrendingStore.shared
    /// Bundle 178: Circle store (card subtitle while in a
    /// room) + Your Blends shelf rows.
    @State private var circle = CircleStore.shared
    @State private var blends: [BlendSummary] = []
    @State private var pendingBlends = 0
    /// Chart entry being search-resolved after a tap (no video_id):
    /// its card shows a spinner until playback starts or it fails.
    @State private var resolvingChartId: String?
    /// Mood whose queue is being fetched after a tap; its card's
    /// play disc spins so the tap never looks dead.
    @State private var loadingMoodKey: String?
    /// Day 0: (shelfId:trackId) pairs already logged for this load.
    /// onAppear fires again on every re-render, so without this the
    /// same card would log an impression per scroll.
    @State private var loggedImpressions: Set<String> = []
    /// Bundle185 top-row filter chips (Excel Dec 26).
    @State private var homeFilter = "All"

    private func logImpression(shelf: Shelf, track: Track, position: Int) {
        let key = "\(shelf.id):\(track.id)"
        guard !loggedImpressions.contains(key) else { return }
        loggedImpressions.insert(key)
        API.shared.markImpression(track, shelf: shelf.id, position: position)
    }
    /// Shelf ids pushed as detail pages. Tapping a mix / essentials /
    /// radio / album card opens its page instead of playing at once.
    /// This lives on the shared Navigation now, so the floating top bar
    /// knows a detail is open and shows a back button, not the gear.

    // Bundle185 (Excel Dec 26 17:38, "Spotify dont look like
    // this"): no PERSONAL RADIO pill, no giant Home title, no
    // "Made from what you actually play." Top row = avatar +
    // THEMIS filter chips All/Music/Blend/Circle (no Podcasts/
    // Audiobooks/Premium/Wrapped/green); content starts right
    // below. Avatar -> You. Bundle 187 (Excel Dec 27, "no way
    // to Settings"): the 185 row dropped the floating gear and
    // nothing anywhere set showSettings, so Settings was
    // unreachable. Plain gear at the row's trailing end (no
    // disc, Spotify-style) opens the Settings sheet directly.
    /// Bundle195: dedupe chart rows (Hello twice) by video id,
    /// else normalized title+artist. Best rank wins.
    private func deduped(_ tracks: [TrendingItem]) -> [TrendingItem] {
        // Bundle196: duplicate uploads have DIFFERENT video ids
        // (Hello T_vF2mo5GC0 + udfCbM36dAQ), so videoId keying
        // passed both. Identity = canonical title + lead artist:
        // brackets/upload noise stripped, letters/digits only.
        func canon(_ raw: String) -> String {
            var t = raw.lowercased()
            t = t.replacingOccurrences(of: "\\([^)]*\\)", with: " ", options: .regularExpression)
            t = t.replacingOccurrences(of: "\\[[^]]*\\]", with: " ", options: .regularExpression)
            for w in ["official video", "official audio", "official", "lyric video", "lyrics", "visualizer", "audio", "video", "hd", "hq", "mv"] {
                t = t.replacingOccurrences(of: w, with: " ")
            }
            return t.filter { $0.isLetter || $0.isNumber }
        }
        var seen = Set<String>(); var out: [TrendingItem] = []
        for t in tracks.sorted(by: { $0.rank < $1.rank }) {
            let lead = t.artist.split(separator: ",").first.map(String.init) ?? t.artist
            let key = canon(t.title) + "|" + canon(lead)
            if seen.insert(key).inserted { out.append(t) }
        }
        return out
    }
    private var heroSection: some View {
        HStack(spacing: 10) {
            Button { nav.showProfileDrawer = true } label: {
                AvatarCircle(
                    picture: session.me?.picture,
                    initial: String((session.me?.displayName ?? "?")
                        .prefix(1)).uppercased())
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(PlainHit())
            .accessibilityIdentifier("home-avatar")
            .accessibilityLabel("Profile menu")
            ForEach(["All", "Music", "Blend", "Circle"], id: \.self) { chip in
                Button { homeFilter = chip } label: {
                    Text(chip)
                        .font(.themis(13.5, weight: homeFilter == chip ? .bold : .medium))
                        .foregroundStyle(homeFilter == chip ? Theme.bg : Theme.text)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(Capsule().fill(
                            homeFilter == chip ? Color.white : Theme.surfaceHi))
                        .contentShape(Capsule())
                }
                .buttonStyle(PlainHit())
                .accessibilityIdentifier("home-chip-\(chip.lowercased())")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.shelfMargin)
    }

    // Bundle 185 (Excel Dec 26 "Copy Spotify closer"): full-row
    // density -- 2 cards + third peeking (159pt at 414pt wide,
    // scaled; see Theme.shelfCardWidth). Mood/Circle/Blend rows
    // use the same card so every Home row is full.
    private var cardWidth: CGFloat { Theme.shelfCardWidth }
    private var moodCardWidth: CGFloat { Theme.shelfCardWidth }

    /// DJ entry (Excel approved 2026-12-20): FIRST card in the
    /// Pick a mood row, same square card + labels below as the
    /// moods. No text on the card: C dots morph ring + light
    /// bars, silver/white gradient on black, play circle
    /// bottom-right. Opens the DJ screen.
    private var djCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                Button { nav.showDJ = true } label: {
                    // Approved mockup art exactly (dj-under-mood):
                    // vertical silver horizon gradient, upright dot
                    // oval, thin light bars. NOT the DJ screen's
                    // morphing ring -- at card size that distorted
                    // into a horizontal blob with oversized bars.
                    DJCardArt()
                    .frame(width: moodCardWidth, height: moodCardWidth)
                    .clipShape(RoundedRectangle(cornerRadius: moodCardWidth * 0.14,
                                                style: .continuous))
                }
                .buttonStyle(PlainHit())
                .accessibilityIdentifier("home-dj-button")
                .accessibilityLabel("DJ, your personal DJ")
            }
            Button { nav.showDJ = true } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("DJ")
                        .font(.themis(16, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text("your personal DJ")
                        .font(.themis(13.5))
                        .foregroundStyle(Theme.shelfGrey)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
        }
        .frame(width: moodCardWidth, alignment: .leading)
        // Warm the exact DJ opening line (am_echo) while browsing,
        // so tapping DJ speaks instantly instead of waiting on
        // server synth or falling back to a wrong voice.
        .onAppear { if FeatureFlags.djEnabled { DJVoice.shared.prefetchOpening() } }
    }


    /// Circle entry (bundle 178, Excel Dec 25 scrap DJ): takes
    /// the DJ card's exact slot -- first card in the mood row,
    /// same square + labels. Own black C shade gradient
    /// (#242424 -> #121212) with overlapping rings only, same
    /// as Android CircleHomeCard -- no people mark (Excel
    /// Dec 26), no new accent colour. While in a room the
    /// subtitle says so and the card reopens the room.
    private var circleCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                Button { nav.showCircle = true } label: {
                    ZStack {
                        LinearGradient(colors: [Theme.surfaceHi, Theme.bg],
                                       startPoint: .top, endPoint: .bottom)
                        Circle()
                            .stroke(Color.white, lineWidth: 2)
                            .frame(width: moodCardWidth * 0.52,
                                   height: moodCardWidth * 0.52)
                            .offset(x: -moodCardWidth * 0.10, y: -moodCardWidth * 0.06)
                        Circle()
                            .stroke(Theme.faint, lineWidth: 2)
                            .frame(width: moodCardWidth * 0.52,
                                   height: moodCardWidth * 0.52)
                            .offset(x: moodCardWidth * 0.10, y: -moodCardWidth * 0.06)
                    }
                    .frame(width: moodCardWidth, height: moodCardWidth)
                    .clipShape(RoundedRectangle(cornerRadius: moodCardWidth * 0.14,
                                                style: .continuous))
                }
                .buttonStyle(PlainHit())
                .accessibilityIdentifier("home-circle-button")
                .accessibilityLabel("Circle, listen together")
            }
            Button { nav.showCircle = true } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Circle")
                        .font(.themis(16, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text(circle.room == nil
                         ? "listen together"
                         : "in a Circle · \(circle.memberCount)")
                        .font(.themis(13.5))
                        .foregroundStyle(Theme.shelfGrey)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
        }
        .frame(width: moodCardWidth, alignment: .leading)
    }

    /// Bundle198 Blend/Circle surfaces: one always-visible
    /// entry row (invite counts ride along), same overlays the
    /// mood card and Blend shelf open.
    private var blendCircleRow: some View {
        HStack(spacing: Theme.shelfGap) {
            if FeatureFlags.blendEnabled {
                Button {
                    nav.blendId = nil
                    nav.showBlend = true
                } label: {
                    HStack(spacing: 10) {
                        GradientCover(key: "blend")
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Blend")
                                .font(.themis(15, weight: .bold))
                                .foregroundStyle(Theme.text)
                            Text(pendingBlends > 0
                                 ? "\(pendingBlends) invite\(pendingBlends == 1 ? "" : "s") waiting"
                                 : "You + a friend, daily")
                                .font(.themis(12.5))
                                .foregroundStyle(Theme.dim)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
                .accessibilityIdentifier("home-blend-entry")
            }
            if FeatureFlags.circleEnabled {
                Button { nav.showCircle = true } label: {
                    HStack(spacing: 10) {
                        GradientCover(key: "circle")
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Circle")
                                .font(.themis(15, weight: .bold))
                                .foregroundStyle(Theme.text)
                            Text("Listen together")
                                .font(.themis(12.5))
                                .foregroundStyle(Theme.dim)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
                .accessibilityIdentifier("home-circle-entry")
            }
        }
        .padding(.horizontal, Theme.shelfMargin)
    }

    /// Your Blends shelf (bundle 178): one card per Blend
    /// (25 from you + 25 from your partner, daily), then the
    /// invite card. Always present when Blend is on, even
    /// with zero Blends -- the invite card is the entry.
    private var blendsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Your Blends")
                    .font(.themis(22, weight: .bold))
                    .tracking(-0.8)
                    .foregroundStyle(Theme.text)
                if pendingBlends > 0 {
                    Text("\(pendingBlends) invite\(pendingBlends == 1 ? "" : "s") waiting")
                        .font(.themis(13))
                        .foregroundStyle(Theme.dim)
                }
            }
            .padding(.horizontal, Theme.shelfMargin)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.shelfGap) {
                    ForEach(blends) { blend in
                        Button {
                            nav.blendId = blend.id
                            nav.showBlend = true
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                BlendCoverMosaic(tracks: blend.coverTracks,
                                                 size: cardWidth)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Blend")
                                        .font(.themis(13))
                                        .foregroundStyle(Theme.shelfGrey)
                                        .lineLimit(1)
                                    Text("You + \(blend.partner.label)")
                                        .font(.themis(16, weight: .bold))
                                        .tracking(-0.3)
                                        .foregroundStyle(Theme.text)
                                        .lineLimit(1)
                                    Text(blend.matchLine)
                                        .font(.themis(13.5))
                                        .foregroundStyle(Theme.shelfGrey)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: cardWidth, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainHit())
                        .accessibilityIdentifier("home-blend-card")
                    }
                    Button {
                        nav.blendId = nil
                        nav.showBlend = true
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            ZStack {
                                GradientCover(key: "blend")
                                BlendMark(size: cardWidth * 0.5)
                            }
                            .frame(width: cardWidth, height: cardWidth)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius,
                                                        style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Blend with a friend")
                                    .font(.themis(16, weight: .bold))
                                    .tracking(-0.3)
                                    .foregroundStyle(Theme.text)
                                    .lineLimit(1)
                            }
                        }
                        .frame(width: cardWidth, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainHit())
                    .accessibilityIdentifier("home-blend-invite")
                }
                .padding(.horizontal, Theme.shelfMargin)
            }
        }
        .accessibilityIdentifier("home-blends-row")
    }

    /// Best-effort shelf load beside Home's own: a failed
    /// Blend list hides the cards, never blocks Home.
    private func loadBlends() async {
        guard FeatureFlags.blendEnabled else { return }
        if let payload = try? await API.shared.blends() {
            blends = payload.blends
            pendingBlends = payload.pending.count
        }
    }


    /// Bundle191: mood tiles carry the A Mesh Bloom gradient
    /// cover WITH the mood title on the art, like smart covers
    /// (was a real-cover collage with labels only below).
    private func moodArt(moodIndex: Int, mood: Mood) -> some View {
        GradientCover(key: mood.key, title: mood.name, sub: mood.sub)
    }

    /// "Pick a mood. Press play." -- six mood cards under the hero.
    /// Each mood keeps one curated cover style / stock pair / pattern
    /// (the mockups' assignment), so the row shows the whole cover
    /// mix at a glance and a mood never changes its look. Tapping a
    /// card (or its play disc) asks the server for that mood's queue
    /// and plays it; nothing is prefetched, so Home stays light.
    private var moodSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Pick a mood. Press play.")
                    .font(.themis(22, weight: .bold))
                    .tracking(-0.8)
                    .foregroundStyle(Theme.text)
                Text("Songs for each mood")
                    .font(.themis(13))
                    .foregroundStyle(Theme.dim)
            }
            .padding(.horizontal, Theme.shelfMargin)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.shelfGap) {
                    // Bundle 178: Circle takes the DJ slot.
                    // DJ card only returns if the flag flips back.
                    if FeatureFlags.circleEnabled {
                        circleCard
                    } else if FeatureFlags.djEnabled {
                        djCard
                    }
                    ForEach(Array(Mood.all.enumerated()), id: \.element.id) { moodIndex, mood in
                        VStack(alignment: .leading, spacing: 8) {
                            Button { playMood(mood) } label: {
                                // Bundle185: real cover art collage
                                // from loaded shelves/charts, never a
                                // generated pattern, no white play
                                // overlay; labels below the art.
                                moodArt(moodIndex: moodIndex, mood: mood)
                                    .frame(width: moodCardWidth, height: moodCardWidth)
                                    .clipShape(RoundedRectangle(
                                        cornerRadius: Theme.artRadius,
                                        style: .continuous))
                                    .overlay {
                                        if loadingMoodKey == mood.key {
                                            ProgressView()
                                                .tint(.white)
                                        }
                                    }
                            }
                            .buttonStyle(PlainHit())
                            .accessibilityIdentifier("home-mood-\(mood.key)")
                            Button { playMood(mood) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(mood.name)
                                        .font(.themis(16, weight: .bold))
                                        .foregroundStyle(Theme.text)
                                        .lineLimit(1)
                                    Text(mood.sub)
                                        .font(.themis(13.5))
                                        .foregroundStyle(Theme.shelfGrey)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PlainHit())
                        }
                        .frame(width: moodCardWidth, alignment: .leading)
                    }
                }
                .padding(.horizontal, Theme.shelfMargin)
            }
        }
        .accessibilityIdentifier("home-mood-row")
    }

    /// Tap a mood: GET /mood/{key}, play the returned queue from the
    /// top. An empty or failed queue says so -- never a dead tap.
    private func playMood(_ mood: Mood) {
        guard loadingMoodKey == nil else { return }
        loadingMoodKey = mood.key
        Task {
            defer { loadingMoodKey = nil }
            do {
                let payload = try await API.shared.mood(key: mood.key)
                let tracks = payload.items.filter { $0.isPlayable }
                if tracks.isEmpty {
                    ToastCenter.shared.show("No songs for \(mood.name) yet.")
                } else {
                    player.play(tracks, startAt: 0)
                }
            } catch {
                ToastCenter.shared.show("Could not queue \(mood.name).")
            }
        }
    }

    /// Consecutive shelves sharing a `group` render as one card row under
    /// that header (Spotify's "For fans of X" / "Made For You" sections).
    private var sections: [[Shelf]] {
        var out: [[Shelf]] = []
        for shelf in shelves {
            if let g = shelf.group, !g.isEmpty,
               let last = out.last, last.first?.group == g {
                out[out.count - 1].append(shelf)
            } else {
                out.append([shelf])
            }
        }
        return out
    }

    /// Bundle 185 Made-for-you feature card: the first daily/top
    /// mix shelf renders once, full-width, instead of as a row
    /// card (see featureCard). Nil when the server sent no mix --
    /// no card is invented.
    /// Bundle190 mixes row: every Mix shelf (genre-family +
    /// artist clusters, Mix 01-06 from the server) in ONE
    /// horizontal row, mixes only. Personalized per account.
    private var mixShelves: [Shelf] {
        shelves.filter {
            ($0.kind == "daily_mix" || $0.kind == "top_mix")
                && !$0.items.isEmpty
        }
    }

    private func isCardKind(_ shelf: Shelf) -> Bool {
        ["this_is", "radio", "daily_mix", "top_mix", "album"].contains(shelf.kind ?? "")
    }
    @State private var loading = true
    @State private var error: String?
    /// Endless Home: the offset (in seeds) for the next /personal/home/more
    /// page, whether the server has more seeds, and a guard so one page
    /// loads at a time. Reset by load().
    @State private var moreOffset = 0
    @State private var hasMore = true
    @State private var loadingMore = false
    /// When the shelves were last loaded, so returning to the tab
    /// refreshes them when they are stale (>60s) instead of showing
    /// yesterday's Home forever.
    @State private var lastLoadAt: Date?

    private var shelvesStale: Bool {
        guard let last = lastLoadAt else { return true }
        return Date().timeIntervalSince(last) > 60
    }

    var body: some View {
        NavigationStack(path: $nav.homePath) {
            ScrollView {
                // Bundle201 (Excel): profile+chips pinned at the
                // top like the Blend "You + …" header -- they
                // follow the scroll (overlay below), transparent
                // with NO black block behind them, and content
                // scrolls under. The top content margin keeps
                // the first row clear of the pinned row at rest.
                VStack(alignment: .leading, spacing: 18) {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if loading {
                        skeleton
                    } else if let error {
                        ErrorNote(message: error) { Task { await load() } }
                    } else {
                        if homeFilter == "All" || homeFilter == "Music" {
                            moodSection
                        }
                        if homeFilter == "Circle" {
                            // Circle chip: the Circle entry alone,
                            // full row, no mood shelf around it.
                            HStack(spacing: Theme.shelfGap) { circleCard }
                                .padding(.horizontal, Theme.shelfMargin)
                        }
                        if FeatureFlags.blendEnabled
                            && (homeFilter == "All" || homeFilter == "Blend") {
                            blendsSection
                        }
                        // Bundle198: Release Radar + Daylist row,
                        // and a Blend/Circle entry row that is
                        // always reachable (not only inside the
                        // mood row / Blend shelf).
                        if homeFilter == "All" || homeFilter == "Music" {
                            RadarDaylistRow()
                        }
                        if homeFilter == "All" {
                            blendCircleRow
                        }
                        // The three chart rows, in order. Each hides
                        // when its chart is empty.
                        if (homeFilter == "All" || homeFilter == "Music") && !trending.items.isEmpty {
                            chartSection(
                                title: "Trending now on THEMIS",
                                subtitle: "Last 24 hours · on THEMIS",
                                items: deduped(trending.items),
                                identifier: "home-trending-row",
                                cardPrefix: "home-trending")
                        }
                        if (homeFilter == "All" || homeFilter == "Music") && !trending.globalItems.isEmpty {
                            chartSection(
                                title: "Trending now",
                                subtitle: "Around the world",
                                items: deduped(trending.globalItems),
                                identifier: "home-global-row",
                                cardPrefix: "home-global")
                        }
                        if (homeFilter == "All" || homeFilter == "Music") && !trending.countryItems.isEmpty {
                            chartSection(
                                title: trending.countryTitle
                                    ?? trending.countryName.map { "Top \($0) hits" }
                                    ?? "Top hits",
                                subtitle: nil,
                                items: deduped(trending.countryItems),
                                identifier: "home-country-row",
                                cardPrefix: "home-country")
                        }
                        if (homeFilter == "All" || homeFilter == "Music")
                            && !mixShelves.isEmpty {
                            mixesSection
                        }
                        ForEach(homeFilter == "All" || homeFilter == "Music" ? Array(sections.enumerated()) : [], id: \.offset) { _, rawSection in
                            // Mixes already rendered in the mixes
                            // row above; never twice.
                            let mixIds = Set(mixShelves.map(\.id))
                            let section = rawSection.filter { !mixIds.contains($0.id) }
                            if let first = section.first {
                                if first.kind == "artist_row" {
                                    artistRowSection(first)
                                } else if let group = first.group, !group.isEmpty {
                                    cardSection(header: group, subtitle: nil, shelves: section)
                                } else if isCardKind(first) {
                                    cardSection(header: first.title, subtitle: first.subtitle, shelves: section)
                                } else {
                                    trackSection(first)
                                }
                            }
                        }
                        // Endless Home: a spinner at the very bottom while
                        // the next page loads (the scroll trigger above
                        // fires loadMore()). Hidden once the server says
                        // there are no more seeds.
                        if hasMore {
                            HStack {
                                Spacer()
                                if loadingMore { WavyLoader() }
                                Spacer()
                            }
                            .padding(.vertical, 16)
                        }
                    }
                }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
            }
            .screenBackground()
            .scrollDismissesKeyboard(.interactively)
            .themisPullRefresh(topPadding: 56) {
                await load()
                await trending.refresh(force: true)
                await loadBlends()
            }
            // Pinned header: transparent, no background fill --
            // only the avatar and the chips themselves paint.
            .overlay(alignment: .top) {
                heroSection
                    .padding(.top, 10)
                    .padding(.bottom, 6)
            }
            // Endless Home: when the user scrolls to the bottom, fetch
            // the next few "More from <artist>" shelves instead of
            // ending the page (see homeEndlessTrigger below).
            .homeEndlessTrigger { await loadMore() }
            .contentMargins(.top, 48, for: .scrollContent)
            .contentMargins(.bottom, Theme.dockContentInset, for: .scrollContent)
            // The floating glass bar is the header on every tab now; a system
            // navigation bar here just cost vertical space and repeated the
            // brand.
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar) // root bar stays (hidden root = double bar on pushes, b124-128)
            // No root backHidden: build 126/127 shots proved it creates a second bar on pushes.
            .navigationDestination(for: String.self) { id in
                if let shelf = shelves.first(where: { $0.id == id }) {
                    ShelfDetailView(shelf: shelf)
                }
            }
        }
        .task { if shelves.isEmpty || shelvesStale { await load() } }
        // Charts load beside the shelves, never in front of them:
        // a slow or missing chart must not delay Home.
        .task { await trending.refresh() }
        .task { await loadBlends() }
        .onAppear { Task { await loadBlends() } }
        // A Home feature-card preview must not keep playing
        // under another tab (owner-scoped, bundle 183 rule).
        .onDisappear { player.stopSongPreview(owner: .home) }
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
            // Warm the first shelves' covers before they scroll
            // into view; letter tiles only on real failure.
            ImageStore.shared.prefetch(
                loaded.prefix(3).flatMap { $0.items.prefix(10) }
                    .map { $0.artURL(size: 320) })
            loggedImpressions.removeAll()
            lastLoadAt = Date()
            // A fresh load restarts the endless pages from the first seed.
            moreOffset = 0
            hasMore = true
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

    /// Endless Home: fetch the next page of "More from <artist>" shelves
    /// from GET /personal/home/more and append them. Paginated (k=3 seeds
    /// a page), never one giant up-front load. Best-effort: a failed page
    /// is silently skipped so a slow page never breaks the Home the user
    /// is already looking at; the next near-bottom scroll retries it.
    private func loadMore() async {
        guard !loadingMore, hasMore, !loading else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let page = try await API.shared.homeMore(userId: session.userId, offset: moreOffset)
            // Dedup by id: a refresh racing a page must not double a shelf.
            let known = Set(shelves.map { $0.id })
            shelves.append(contentsOf: page.shelves.filter { !known.contains($0.id) })
            moreOffset += 3
            hasMore = page.hasMore
        } catch {
            // Best-effort: leave hasMore true so the next scroll retries.
        }
    }

    // MARK: - Shelf sections

    private func sectionHeader(_ title: String, subtitle: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.themis(22, weight: .bold))
                .tracking(-0.8)
                .foregroundStyle(Theme.text)
            Spacer()
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.themis(13))
                    .foregroundStyle(Theme.dim)
            }
        }
        .padding(.horizontal, Theme.shelfMargin)
    }

    /// Bundle 185 artist-led header (mock: round avatar +
    /// "For fans of" / artist name), used only where the shelf
    /// data actually carries an artist. Avatar is that shelf's
    /// first cover -- no artist image field exists on Shelf.
    @ViewBuilder
    private func shelfHeader(_ title: String, subtitle: String?,
                             artist: String?, artTrack: Track?) -> some View {
        if let artist, !artist.isEmpty {
            HStack(spacing: 12) {
                Artwork(url: artTrack?.artURL(size: 160),
                        fallbacks: artTrack?.artFallbacks ?? [],
                        placeholderInitial: artist, placeholderSize: 16)
                    .frame(width: 38, height: 38)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("For fans of")
                        .font(.themis(13))
                        .foregroundStyle(Theme.shelfGrey)
                    Text(artist)
                        .font(.themis(20, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.shelfMargin)
        } else {
            sectionHeader(title, subtitle: subtitle)
        }
    }

    /// Bundle 185 Made-for-you feature card: full-width, deep
    /// colour derived from its own cover (UIImage.deepTintColor),
    /// white text, Preview pill (real best-part preview of the
    /// first song, owner .home), add-to-queue +, white play
    /// circle. Tapping art/title opens the shelf page.
    private var mixesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Your mixes", subtitle: nil)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.shelfGap) {
                    ForEach(mixShelves) { shelf in
                        MadeForYouCard(shelf: shelf) {
                            nav.homePath.append(shelf.id)
                        }
                        .frame(width: 320)
                    }
                }
                .padding(.horizontal, Theme.shelfMargin)
            }
        }
    }

    /// The plain track row: Jump Back In, More like X, New for you.
    private func trackSection(_ shelf: Shelf) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(shelf.title, subtitle: shelf.subtitle)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.shelfGap) {
                    ForEach(Array(shelf.items.enumerated()), id: \.element.id) { offset, track in
                        TrackCard(track: track, width: cardWidth) {
                            if shelf.id == "jump_back_in" {
                                // Jump Back In is one song, not the whole
                                // shelf as a queue.
                                player.playSingle(track)
                            } else if shelf.artist != nil {
                                player.playSingle(track)
                            } else {
                                // (build 64) A mixed shelf is not a
                                // playlist: queueing it raw put LUCKI
                                // after King Krule and repeated the
                                // catalogue. Seed flow from the tap.
                                player.playSingle(track)
                            }
                        }
                        .onAppear { logImpression(shelf: shelf, track: track, position: offset) }
                    }
                }
                .padding(.horizontal, Theme.shelfMargin)
            }
        }
    }

    /// One chart row under the hero (THEMIS / global / country).
    /// Square covers, white #rank badge, delta arrow when the
    /// server sent one; tapping a card plays that song, same as
    /// every other Home track card. Hidden entirely while its
    /// chart is empty (see body).
    private func chartSection(title: String, subtitle: String?,
                              items: [TrendingItem],
                              identifier: String,
                              cardPrefix: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // Chart titles are long ("Trending now on THEMIS"):
            // subtitle under the title, never squeezing it into
            // a two-line wrap beside a right-aligned subtitle.
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.themis(22, weight: .bold))
                    .tracking(-0.8)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.themis(13))
                        .foregroundStyle(Theme.dim)
                }
            }
            .padding(.horizontal, Theme.shelfMargin)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.shelfGap) {
                    ForEach(items) { item in
                        TrendingCard(item: item, width: cardWidth,
                                     identifierPrefix: cardPrefix,
                                     resolving: resolvingChartId == item.id) {
                            playChartItem(item)
                        }
                    }
                }
                .padding(.horizontal, Theme.shelfMargin)
            }
        }
        .accessibilityIdentifier(identifier)
    }

    /// Tap a chart card: play its video_id when it has one; a
    /// global/country entry without one is resolved by search
    /// (search_query, else "artist title") and the best playable
    /// match plays. A failed resolve says so -- never a dead tap.
    private func playChartItem(_ item: TrendingItem) {
        if item.isPlayable {
            player.playSingle(item.track)
            return
        }
        guard resolvingChartId == nil else { return }
        resolvingChartId = item.id
        Task {
            defer { resolvingChartId = nil }
            let payload = try? await API.shared.search(item.fallbackQuery,
                                                       similar: false)
            // Prefer a result that is actually this song (title
            // match) over whatever search ranked first.
            let results = (payload?.results ?? []).filter { $0.isPlayable }
            let wanted = item.title.lowercased()
            let match = results.first {
                $0.title.lowercased().contains(wanted)
                    || wanted.contains($0.displayTitle.lowercased())
            } ?? results.first
            if let match {
                player.playSingle(match)
            } else {
                ToastCenter.shared.show("Could not find \(item.title) to play.")
            }
        }
    }

    /// A row of big cards: This Is / Radio / Daily Mix / Top Mix / Album.
    /// One card per shelf; tapping a card opens that shelf's page. The
    /// queue forms when the user presses Play there -- nothing plays
    /// just from tapping a card.
    private func cardSection(header: String, subtitle: String?, shelves: [Shelf]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            shelfHeader(header, subtitle: subtitle,
                        artist: shelves.first?.artist,
                        artTrack: shelves.first?.items.first)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.shelfGap) {
                    ForEach(shelves) { shelf in
                        MixCard(shelf: shelf, width: cardWidth) {
                            if !shelf.items.isEmpty {
                                nav.homePath.append(shelf.id)
                            }
                        }
                    }
                }
                .padding(.horizontal, Theme.shelfMargin)
            }
        }
    }

    /// Your favorite artists: a row of circular avatars. Tapping one
    /// opens that artist's page.
    private func artistRowSection(_ shelf: Shelf) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(shelf.title, subtitle: shelf.subtitle)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.shelfGap) {
                    ForEach(Array((shelf.artists ?? []).enumerated()), id: \.offset) { _, artist in
                        ArtistCircle(artist: artist, width: cardWidth) {
                            nav.tab = .search
                            nav.searchPath.append(SearchRoute(artist: artist.name))
                        }
                    }
                }
                .padding(.horizontal, Theme.shelfMargin)
            }
        }
    }
}

/// Endless-Home scroll trigger. onScrollGeometryChange only exists on
/// iOS 18+, and the deployment target is iOS 17, so the modifier has to
/// live behind #available -- calling it unconditionally fails the build
/// ("only available in iOS 18.0 or newer"). On iOS 17 this is a no-op:
/// the Home just ends after the fixed shelves there (pull-to-refresh
/// still works). On iOS 18+ (including the user's iOS 26.5 phone) it
/// fires loadMore() when the user scrolls near the bottom -- only when
/// the content is actually scrollable (taller than the screen), so a
/// short Home never cascade-loads every page on sight.
private extension View {
    @ViewBuilder
    func homeEndlessTrigger(_ loadMore: @escaping () async -> Void) -> some View {
        if #available(iOS 18.0, *) {
            self.onScrollGeometryChange(for: Bool.self, of: { geo in
                geo.contentSize.height > geo.containerSize.height + 50
                    && geo.contentOffset.y + geo.containerSize.height > geo.contentSize.height - 300
            }, action: { _, nearBottom in
                if nearBottom { Task { await loadMore() } }
            })
        } else {
            self
        }
    }
}

/// A shelf opened from a card: its cover, title, Play, then the
/// tracks. Nothing plays until the user presses Play (or a track) here.
struct ShelfDetailView: View {
    let shelf: Shelf
    @State private var player = Player.shared

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    Artwork(url: shelf.items.first?.artURL(size: 640),
                            fallbacks: shelf.items.first?.artFallbacks ?? [],
                            placeholderInitial: shelf.title, placeholderSize: 64)
                        .frame(width: 180, height: 180)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius, style: .continuous))
                        .shadow(color: .black.opacity(0.4), radius: 20, y: 10)
                    Text(shelf.title)
                        .font(.themis(24, weight: .bold))
                        .tracking(-0.8)
                        .foregroundStyle(Theme.text)
                    if let subtitle = shelf.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.themis(14))
                            .foregroundStyle(Theme.dim)
                    }
                    Text("\(shelf.items.count) songs")
                        .font(.themis(13))
                        .foregroundStyle(Theme.dim)
                    Button {
                        guard !shelf.items.isEmpty else { return }
                        // Build 167: this shelf playing = Pause,
                        // tap pauses in place instead of restarting.
                        if player.contextIsActive(tracks: shelf.items, artist: shelf.artist) {
                            Haptics.light()
                            player.toggle()
                        } else {
                            player.play(shelf.items, startAt: 0, artist: shelf.artist)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            WebIcon(name: player.contextShowsPause(tracks: shelf.items, artist: shelf.artist)
                                    ? .pause : .play, size: 18)
                            Text(player.contextShowsPause(tracks: shelf.items, artist: shelf.artist)
                                 ? "Pause" : "Play")
                                .font(.themis(16, weight: .bold))
                        }
                        .foregroundStyle(Color.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(PlainHit())
                    .disabled(shelf.items.isEmpty)
                    .padding(.top, 6)
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                ForEach(Array(shelf.items.enumerated()), id: \.element.id) { offset, track in
                    TrackRow(track: track,
                             playing: player.current?.id == track.id,
                             showDuration: false) {
                        if shelf.artist != nil {
                            player.playSingle(track)
                        } else {
                            player.playSingle(track)
                        }
                    }
                }
                .padding(.top, 8)
            }
            .padding(.bottom, Theme.dockPageInset)
        }
        .screenBackground()
        .navigationBarTitleDisplayMode(.inline)
        // No forced toolbar visibility: iOS 26 renders a second bar/back (build 124 audit).
        .pushedDetailChrome()
    }
}

/// One big card for a mix / This Is / Radio / Album shelf.
/// Bundle 185: art is clean -- no MIX / ALBUM / ESSENTIALS /
/// RADIO pill drawn on the cover (Excel Dec 26). The type moves
/// below the art: type 13 grey -> title 16/700 -> artists or
/// subtitle 13.5 grey, up to 2 lines.
private struct MixCard: View {
    let shelf: Shelf
    var width: CGFloat = 148
    var onPlay: () -> Void

    private var typeLabel: String {
        shelf.kind == "album" ? "Album" : "Playlist"
    }

    /// Artists line: the shelf subtitle when the server sent one,
    /// else similar artists, else the first distinct track
    /// artists -- real names only, never invented.
    private var artistsLine: String? {
        if let subtitle = shelf.subtitle, !subtitle.isEmpty {
            return subtitle
        }
        if let similar = shelf.similarArtists, !similar.isEmpty {
            return similar.prefix(3).joined(separator: ", ")
        }
        var seen: [String] = []
        for track in shelf.items where !seen.contains(track.artist) {
            seen.append(track.artist)
            if seen.count == 3 { break }
        }
        return seen.isEmpty ? nil : seen.joined(separator: ", ")
    }

    var body: some View {
        Button(action: onPlay) {
            VStack(alignment: .leading, spacing: 8) {
                Artwork(url: shelf.items.first?.artURL(size: 640), fallbacks: shelf.items.first?.artFallbacks ?? [], placeholderInitial: shelf.title, placeholderSize: 44)
                    .frame(width: width, height: width)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(typeLabel)
                        .font(.themis(13))
                        .foregroundStyle(Theme.shelfGrey)
                        .lineLimit(1)
                    Text(shelf.title)
                        .font(.themis(16, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(2)
                    if let artistsLine {
                        Text(artistsLine)
                            .font(.themis(13.5))
                            .foregroundStyle(Theme.shelfGrey)
                            .lineLimit(2)
                    }
                }
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainHit())
    }
}

/// Bundle 185 Made-for-you feature card (see HomeView.featureCard).
/// Owns its tint state: deep colour from the first cover, loaded
/// through ImageStore so it shares the shelf art cache.
private struct MadeForYouCard: View {
    let shelf: Shelf
    var onOpen: () -> Void
    @State private var player = Player.shared
    @State private var tint: Color?

    private var first: Track? { shelf.items.first }
    private var previewing: Bool {
        first != nil && player.previewTrackId == first?.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: onOpen) {
                HStack(spacing: 14) {
                    Artwork(url: first?.artURL(size: 320),
                            fallbacks: first?.artFallbacks ?? [],
                            placeholderInitial: shelf.title,
                            placeholderSize: 28)
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius,
                                                    style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(shelf.subtitle?.isEmpty == false
                             ? shelf.subtitle! : "Made for you")
                            .font(.themis(13.5))
                            .foregroundStyle(Color.white.opacity(0.75))
                            .lineLimit(1)
                        Text(shelf.title)
                            .font(.themis(16, weight: .bold))
                            .foregroundStyle(Color.white)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
            .accessibilityIdentifier("home-feature-open")
            if let first {
                Text("\(first.title) · \(first.artist)")
                    .font(.themis(13.5))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .lineLimit(1)
            }
            HStack(spacing: 14) {
                if let first {
                    Button {
                        if previewing {
                            player.stopSongPreview(owner: .home)
                        } else {
                            player.startSongPreview(track: first,
                                                    owner: .home)
                        }
                    } label: {
                        Text(previewing ? "Stop preview" : "Preview")
                            .font(.themis(12.5, weight: .medium))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .overlay(Capsule().stroke(
                                Color.white.opacity(0.55), lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PlainHit())
                    .accessibilityIdentifier("home-feature-preview")
                    Button {
                        player.addToQueue(first)
                        ToastCenter.shared.show("Added to queue.")
                    } label: {
                        WebIcon(name: .add, size: 22)
                            .foregroundStyle(Color.white)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainHit())
                    .accessibilityLabel("Add \(first.title) to queue")
                }
                Spacer(minLength: 0)
                Button {
                    player.stopSongPreview(owner: .home)
                    player.play(shelf.items, startAt: 0,
                                artist: shelf.artist)
                } label: {
                    ZStack {
                        Circle().fill(Color.white)
                        WebIcon(name: .play24, size: 22)
                            .foregroundStyle(Color.black)
                    }
                    .frame(width: 48, height: 48)
                    .contentShape(Circle())
                }
                .buttonStyle(PlainHit())
                .accessibilityIdentifier("home-feature-play")
                .accessibilityLabel("Play \(shelf.title)")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(tint ?? Theme.surfaceHi))
        .animation(.easeInOut(duration: 0.35), value: tint)
        .task(id: first?.id) {
            tint = nil
            if let image = await ImageStore.shared.firstImage(
                candidates: [first?.artURL(size: 320)]
                    + (first?.artFallbacks ?? [])),
               !Task.isCancelled {
                tint = image.deepTintColor
            }
        }
    }
}

/// One circular artist avatar for the "Your favorite artists" row.
private struct ArtistCircle: View {
    let artist: ShelfArtist
    var width: CGFloat = Theme.shelfCardWidth
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 8) {
                // Bundle 185: favorite artists at full shelf
                // density, round art (mock 159pt round).
                // Bundle201: artist image -> top-track cover
                // (the videoId art at two sizes + CDN frame)
                // -> initial letter, never a blank circle.
                Artwork(
                    url: artist.videoId.flatMap { API.artURL(videoId: $0, size: 320) },
                    fallbacks: [
                        artist.videoId.flatMap { API.artURL(videoId: $0, size: 480) },
                        artist.videoId.flatMap {
                            URL(string: "https://i.ytimg.com/vi/\($0)/hqdefault.jpg")
                        },
                    ],
                    placeholderInitial: artist.name,
                    placeholderSize: 44
                )
                .frame(width: width, height: width)
                .clipShape(Circle())
                Text(artist.name)
                    .font(.themis(16, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text("Artist")
                    .font(.themis(13))
                    .foregroundStyle(Theme.shelfGrey)
                    .lineLimit(1)
            }
            .frame(width: width)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainHit())
    }
}

struct ErrorNote: View {
    let message: String
    var retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Could not load")
                .font(.themis(14, weight: .medium))
                .foregroundStyle(Theme.text)
            Text(message)
                .font(.themis(13))
                .foregroundStyle(Theme.dim)
            Button("Try again", action: retry)
                .font(.themis(13, weight: .bold))
                .foregroundStyle(Theme.accent)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .padding(.horizontal, Theme.shelfMargin)
    }
}

/// One Home mood. The key is the /mood/{key} slug (snake_case, the
/// same convention as smart keys and shelf kinds); kind / pattern /
/// pairIndex are its permanent cover look from the mockups -- a mood
/// keeps its style, and the six together show the whole mix (mosaic,
/// hero-blur, film-strip, diagonal, waveform, diagonal-checker).
struct Mood: Identifiable {
    let key: String
    let name: String
    let sub: String
    let kind: CoverStyleKind
    let pattern: CoverPattern
    let pairIndex: Int
    var id: String { key }

    static let all: [Mood] = [
        Mood(key: "slow-morning", name: "Slow Morning", sub: "soft start",
             kind: .mosaic, pattern: .waves, pairIndex: 0),
        Mood(key: "locked-in", name: "Locked In", sub: "focus flow",
             kind: .heroBlur, pattern: .stripes, pairIndex: 1),
        Mood(key: "night-drive", name: "Night Drive", sub: "after dark",
             kind: .filmStrip, pattern: .dots, pairIndex: 2),
        Mood(key: "heartbreak", name: "Heartbreak", sub: "in your feelings",
             kind: .diagonal, pattern: .halftone, pairIndex: 3),
        Mood(key: "gym-mode", name: "Gym Mode", sub: "no skips",
             kind: .waveform, pattern: .grid, pairIndex: 4),
        Mood(key: "afrobeats-heat", name: "Afrobeats Heat", sub: "outside energy",
             kind: .diagonal, pattern: .checker, pairIndex: 5),
    ]
}

/// DJ home card art, restored to Excel's approved mockup
/// (themis-dj-under-mood) exactly: black top fading to a silver
/// horizon glow at the bottom, an upright oval of white dots
/// (largest bottom-left, smallest top-right) around thin light
/// bars. All geometry scales with the card, so it matches the
/// mockup at any screen size. Static -- the morphing ring lives
/// on the DJ screen only.
private struct DJCardArt: View {
    var body: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: Color(white: 0.055), location: 0),
                    .init(color: Color(white: 0.10), location: 0.45),
                    .init(color: Color(white: 0.22), location: 0.68),
                    .init(color: Color(white: 0.42), location: 0.85),
                    .init(color: Color(white: 0.62), location: 0.95),
                    .init(color: Color(white: 0.78), location: 1),
                ],
                startPoint: .top, endPoint: .bottom)
            // Horizon glow, bottom centre.
            RadialGradient(
                colors: [Color.white.opacity(0.45), Color.white.opacity(0)],
                center: UnitPoint(x: 0.5, y: 1.05),
                startRadius: 0, endRadius: 80)
            Canvas { context, size in
                let w = size.width
                let centre = CGPoint(x: w * 0.5, y: size.height * 0.48)
                // Upright dot oval.
                let dots = 72
                for i in 0..<dots {
                    let a = Double(i) / Double(dots) * 2 * Double.pi
                    let wave = pow(0.5 + 0.5 * cos(a - 2.36), 2)
                    let radius = w * CGFloat(0.004 + 0.0095 * wave)
                    let p = CGPoint(x: centre.x + cos(a) * w * 0.265,
                                    y: centre.y + sin(a) * size.height * 0.30)
                    context.fill(
                        Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius,
                                               width: radius * 2, height: radius * 2)),
                        with: .color(.white.opacity(0.35 + 0.65 * wave)))
                }
                // Thin light bars, mockup heights.
                let heights: [Double] = [0.35, 0.55, 0.82, 0.48, 0.92, 0.62, 1.0,
                                         0.58, 0.86, 0.5, 0.76, 0.46, 0.62]
                let totalW = w * 0.47
                let barW = w * 0.016
                let gap = (totalW - CGFloat(heights.count) * barW)
                    / CGFloat(heights.count - 1)
                for (i, frac) in heights.enumerated() {
                    let h = size.height * 0.145 * CGFloat(frac)
                    let x = centre.x - totalW / 2 + CGFloat(i) * (barW + gap)
                    context.fill(
                        Path(roundedRect: CGRect(x: x, y: centre.y - h / 2,
                                                 width: barW, height: h),
                             cornerRadius: barW / 2),
                        with: .color(.white))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
