import SwiftUI

struct SearchView: View {
    @State private var player = Player.shared
    @State private var nav = Navigation.shared
    @State private var results: [Track] = []
    @State private var suggestions: [Suggestion] = []
    @State private var suggestTask: Task<Void, Never>?
    @State private var similar: [Track] = []
    @State private var versions: [Track] = []
    @State private var artistTracks: [Track] = []
    @State private var artistMatch = false
    @State private var recentTracks: [Track] = []
    @State private var seed: Track?
    @State private var searching = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    /// (du/151) Monotonically increasing search sequence. A fetch applies
    /// its results only when its sequence is still the latest — a stale
    /// response that lands after a newer query must not overwrite it.
    @State private var searchSeq = 0
    @State private var genres: [GenreBrowseItem] = []
    @State private var people: [PersonHit] = []
    @State private var recent: [String] = UserDefaults.standard.stringArray(forKey: "themis.recentSearches") ?? []

    private var artistName: String? {
        guard let name = seed?.artist, !name.isEmpty else { return nil }
        return name.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces).themisArtist }
    }

    var body: some View {
        NavigationStack(path: $nav.searchPath) {
            ScrollView {
                // Build 119: tight spacing + flattened sections below.
                // Sections used to be non-lazy VStacks inside this
                // LazyVStack, so EVERY result row (artwork, context
                // menu, warm() network call) was built the moment
                // results landed -- scrolling then fought dozens of
                // live rows and duplicate track ids across sections.
                LazyVStack(alignment: .leading, spacing: 6) {
                    // (dt/150) Suggestions collapse once results arrive
                    // for the current query — the page is results, not
                    // suggestions + results.
                    if !nav.query.isEmpty, !suggestionRows.isEmpty, results.isEmpty, people.isEmpty {
                        suggestionList
                    }
                    if searching && results.isEmpty && people.isEmpty {
                        SkeletonTracks(count: 8)
                            .padding(.top, 4)
                    } else if let error {
                        ErrorNote(message: error) { run(nav.query) }
                    } else if results.isEmpty, people.isEmpty, !nav.query.isEmpty {
                        // A finished search with no hits must say so.
                        // Showing the generic empty state here made it
                        // look like the search never ran at all.
                        VStack(alignment: .leading, spacing: 8) {
                            Text("No results for “\(nav.query)”")
                                .font(.themis(15, weight: .bold))
                                .foregroundStyle(Theme.text)
                            Text("Check the spelling, or try an artist or a song title.")
                                .font(.themis(14))
                                .foregroundStyle(Theme.dim)
                            // Bundle198 fuzzy "Did you mean":
                            // closest known names, one tap to retry.
                            let guesses = FuzzySearch.ranked(
                                query: nav.query,
                                candidates: suggestions.map(\.text) + recent
                                    + genres.map(\.genre)
                                    + recentTracks.flatMap { [$0.artist, $0.title] })
                            if !guesses.isEmpty {
                                Text("Did you mean")
                                    .font(.themis(13, weight: .bold))
                                    .foregroundStyle(Theme.dim)
                                    .padding(.top, 6)
                                FlowChips(items: guesses) { guess in
                                    nav.query = guess
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                    } else if results.isEmpty && people.isEmpty {
                        emptyState
                    } else {
                        if !people.isEmpty { peopleSection }
                        if let seed, let artistName, artistMatch {
                            ArtistCard(name: artistName, artURL: seed.artURL(size: 480),
                                       count: artistTracks.count + 1)
                                .padding(.horizontal, 16)
                        }
                        section("Songs", tracks: results)
                        if !versions.isEmpty {
                            section("More releases", tracks: versions)
                        }
                        if !artistTracks.isEmpty, let artistName {
                            section("More from \(artistName)", tracks: artistTracks)
                        }
                        if !similar.isEmpty {
                            section("Because of this", tracks: similar)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
            }
            .screenBackground()
            // First drag scrolls AND the keyboard leaves (build 140).
            // Build 124 set .never, so the keyboard stayed parked
            // over the results: the visible strip was tiny, the dock
            // + keyboard covered the rest, and scrolling read as
            // broken -- drag down first, then up. CI never caught it
            // because the test tapped Done before dragging. The root
            // ignores the keyboard safe area, so this ScrollView's
            // frame does not resize when the keyboard goes: no jump.
            .scrollDismissesKeyboard(.immediately)
            .contentMargins(.top, 58, for: .scrollContent)
            .contentMargins(.bottom, Theme.dockContentInset, for: .scrollContent)
            // Search lives in the floating glass bar, so the tab is only the
            // results list. Nothing repeats the field or eats a nav bar.
            .onChange(of: nav.query) { _, newValue in schedule(newValue) }
            .task { await loadGenres() }
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar) // root bar stays (hidden root = double bar on pushes, b124-128)
            // No root backHidden: build 126/127 shots proved it creates a second bar on pushes.
            .navigationDestination(for: SearchRoute.self) { route in
                ArtistView(name: route.artist)
            }
            .navigationDestination(for: GenreRoute.self) { route in
                GenreStationView(genre: route.genre)
            }
        }
    }

    /// People come first, always: an @handle (or a name) is a person
    /// lookup, and burying them under song matches made listeners
    /// unfindable. Tap opens their profile.
    private var peopleSection: some View {
        // Group, not VStack: children of a Group become direct
        // LazyVStack children and are built lazily as they scroll in.
        Group {
            Text("People")
                .font(.themis(12, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(Theme.dim)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 2)
            ForEach(people) { person in
                NavigationLink { OtherProfileView(handle: person.username) } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().fill(Theme.surfaceHi).frame(width: 44, height: 44)
                            if let pic = person.picture, !pic.isEmpty, let url = API.mediaURL(pic) {
                                Artwork(url: url).frame(width: 44, height: 44).clipShape(Circle())
                            } else {
                                Text(String(displayNameOnly(person.name).prefix(1)).uppercased())
                                    .font(.themis(15, weight: .bold))
                                    .foregroundStyle(Theme.text)
                            }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(displayNameOnly(person.name))
                                .font(.themis(15, weight: .bold))
                                .foregroundStyle(Theme.text).lineLimit(1)
                            Text("@\(person.username)")
                                .font(.themis(13))
                                .foregroundStyle(Theme.dim).lineLimit(1)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 16).padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
                .accessibilityIdentifier("search-person-\(person.username)")
            }
        }
    }

    /// Recent searches matching the query plus live suggestions, in the
    /// mod's order: your own recent searches first, then catalogue hits.
    private var suggestionRows: [(text: String, recent: Bool)] {
        // Bundle198 fuzzy: a typo still surfaces your recent
        // searches ("temz" -> "Tems"), ranked closest first.
        var rows: [(text: String, recent: Bool)] = []
        for item in FuzzySearch.ranked(query: nav.query,
                                       candidates: recent, limit: 4) {
            rows.append((item, true))
        }
        for sug in suggestions where !rows.contains(where: { $0.text.lowercased() == sug.text.lowercased() }) {
            rows.append((sug.text, false))
        }
        return Array(rows.prefix(4))
    }

    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(suggestionRows, id: \.text) { row in
                HStack(spacing: 14) {
                    Button {
                        nav.query = row.text
                        hideKeyboard()
                    } label: {
                        HStack(spacing: 14) {
                            WebIcon(name: row.recent ? .time_outline : .search_outline, size: 20)
                                .foregroundStyle(Theme.dim)
                            Text(row.text)
                                .font(.themis(16))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(PlainHit())
                    Spacer(minLength: 8)
                    Button {
                        nav.query = row.text
                    } label: {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 16))
                            .foregroundStyle(Theme.dim)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainHit())
                    .accessibilityLabel("Fill search")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
    }

    // Web's empty search: recent searches, then a genre browse grid.
    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 18) {
            if nav.query.isEmpty {
                if !recentTracks.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Recently played")
                            .font(.themis(12, weight: .bold))
                            .tracking(1.1)
                            .foregroundStyle(Theme.dim)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(recentTracks, id: \.id) { track in
                                    Button { player.play([track], startAt: 0) } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Artwork(url: track.artURL(size: 480), fallbacks: track.artFallbacks, placeholderInitial: track.displayTitle, placeholderSize: 36)
                                                .frame(width: 120, height: 120)
                                                .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius, style: .continuous))
                                            Text(track.title)
                                                .font(.themis(12.5, weight: .medium))
                                                .foregroundStyle(Theme.text)
                                                .lineLimit(1)
                                            Text(track.artist)
                                                .font(.themis(11))
                                                .foregroundStyle(Theme.dim)
                                                .lineLimit(1)
                                        }
                                        .frame(width: 120, alignment: .leading)
                                    }
                                    .buttonStyle(PlainHit())
                                    .trackMenu(track)
                                }
                            }
                        }
                    }
                }
                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Recent searches")
                            .font(.themis(12, weight: .bold))
                            .tracking(1.1)
                            .foregroundStyle(Theme.dim)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(recent, id: \.self) { item in
                                    Button { nav.query = item } label: {
                                        Text(item)
                                            .font(.themis(13, weight: .medium))
                                            .foregroundStyle(Theme.text)
                                            .padding(.horizontal, 12).padding(.vertical, 8)
                                            .background(Theme.surface, in: Capsule())
                                    }
                                    .buttonStyle(PlainHit())
                                }
                            }
                        }
                    }
                }
                if genres.isEmpty {
                    Button {
                        Task { await loadGenres() }
                    } label: {
                        HStack(spacing: 8) {
                            Text("Browse genres")
                                .font(.themis(15, weight: .bold))
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Text("Tap to load")
                                .font(.themis(13))
                                .foregroundStyle(Theme.dim)
                        }
                    }
                    .buttonStyle(.plain)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Browse genres")
                                .font(.themis(15, weight: .bold))
                                .foregroundStyle(Theme.text)
                        }
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(genres, id: \.genre) { item in
                                Button { nav.searchPath.append(GenreRoute(genre: item.genre)) } label: {
                                    // Apple Music browse card: the cover fills
                                    // the whole card, a dark gradient keeps the
                                    // label legible, and the genre name sits
                                    // big and bold at the bottom-left. The
                                    // label is an overlay on the Artwork (not
                                    // a ZStack child): the old ZStack let the
                                    // label sit below the card's bottom edge,
                                    // so genre names were clipped in half.
                                    Artwork(url: API.hiResThumb(item.covers.first ?? item.cover),
                                                    fallbacks: [(item.covers.first ?? item.cover).flatMap(URL.init(string:))])
                                        .frame(height: 108)
                                        .overlay(
                                            LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                                        )
                                        .overlay(alignment: .bottomLeading) {
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(displayGenre(item.genre))
                                                    .font(.themis(15, weight: .bold))
                                                    .foregroundStyle(.white)
                                                    .lineLimit(1)
                                                    .font(.themis(12))
                                                    .foregroundStyle(.white.opacity(0.75))
                                                    .lineLimit(1)
                                            }
                                            .padding(12)
                                        }
                                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                }
                                .buttonStyle(PlainHit())
                            }
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("No matches for “\(nav.query)” yet")
                        .font(.themis(15, weight: .medium))
                        .foregroundStyle(Theme.text)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 26)
    }

    private func loadRecentTracks() async {
        guard recentTracks.isEmpty else { return }
        guard let days = try? await API.shared.history() else { return }
        var seen = Set<String>()
        var out: [Track] = []
        for day in days {
            for ht in day.tracks {
                let t = ht.track
                guard t.isPlayable else { continue }
                let key = t.videoId ?? t.id
                if seen.contains(key) { continue }
                seen.insert(key)
                out.append(t)
                if out.count >= 12 { break }
            }
            if out.count >= 12 { break }
        }
        recentTracks = out
    }

    private func loadGenres() async {
        guard genres.isEmpty else { return }
        // The genre grid is the whole "Browse genres" destination, so a
        // single failed fetch on 3G must not leave the page empty for
        // the rest of the session. Retry a few times before giving up.
        for attempt in 0..<3 {
            do {
                let items = try await API.shared.genres()
                if !items.isEmpty {
                    genres = items
                    break
                }
            } catch {
                // Build 174: a decode error (or any non-retryable
                // APIError) will fail identically on retry -- the
                // payload shape will not change 700ms later -- so
                // stop instead of burning two more requests.
                if error is DecodingError { break }
                if let apiError = error as? APIError, !apiError.isRetryable { break }
            }
            if attempt < 2 { try? await Task.sleep(nanoseconds: 700_000_000) }
        }
        await loadRecentTracks()
    }

    /// Web .gb-n uses text-transform: capitalize — first letter of each
    /// word up, the rest untouched (so "R&B" stays "R&B", unlike
    /// String.capitalized which would make it "R&b").
    private func displayGenre(_ s: String) -> String {
        s.split(separator: " ", omittingEmptySubsequences: false)
            .map { w in w.prefix(1).uppercased() + String(w.dropFirst()) }
            .joined(separator: " ")
    }

    @ViewBuilder
    private func section(_ title: String, tracks: [Track]) -> some View {
        // Group flattens into the LazyVStack: rows build as they
        // scroll into view instead of all at once. Deduped within
        // the section and id-scoped by section, because the same
        // track legitimately appears in Songs + More from + Because
        // of this, and duplicate identities in one lazy stack make
        // SwiftUI reuse/jump rows mid-scroll.
        Group {
            Text(title)
                .font(.themis(12, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(Theme.dim)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 2)
            ForEach(deduped(tracks)) { track in
                TrackRow(track: track,
                         playing: player.current?.id == track.id,
                         showDuration: false) {
                    start(track)
                }
                .padding(.horizontal, 16)
                .id("\(title)-\(track.id)")
            }
        }
    }

    private func deduped(_ tracks: [Track]) -> [Track] {
        var seen = Set<String>()
        return tracks.filter { seen.insert($0.id).inserted }
    }

    /// Tapping a search result plays that song, then continues with the
    /// recommender's radio for it. Queuing the result list itself made the
    /// next track whichever other song happened to share the words.
    private func start(_ track: Track) {
        // Tapping a result hides the keyboard (the ScrollView no longer
        // carries a tap gesture for this -- it fought the scroll).
        hideKeyboard()
        // Artist context: refill stays in this track's artist world
        // (artistRadio first), not generic radio drift.
        player.playSingle(track, artist: track.artist)
    }

    private func schedule(_ text: String) {
        task?.cancel()
        error = nil
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            results = []
            suggestions = []
            similar = []
            versions = []
            artistTracks = []
            artistMatch = false
            seed = nil
            people = []
            searching = false
            return
        }
        // (du/156) Clear the old results immediately when a new query is
        // typed, before the debounce + fetch. Otherwise the previous
        // query's songs stay on screen until the new ones arrive.
        results = []
        suggestions = []
        similar = []
        versions = []
        artistTracks = []
        artistMatch = false
        seed = nil
        people = []
        searchSeq += 1
        let seq = searchSeq
        task = Task {
            // One request per pause in typing, not one per keystroke.
            // Search-speed: back to 180ms debounce (was 300ms since
            // build 174; server live=0 + YT race keep results fast).
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            await fetch(trimmed, seq: seq)
        }
        suggestTask?.cancel()
        suggestTask = Task {
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            if let payload = try? await API.shared.suggest(trimmed) {
                guard !Task.isCancelled else { return }
                suggestions = payload.suggestions
            }
        }
    }

    private func run(_ text: String) {
        task?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // (du/156) Same immediate clear as schedule(_:).
        results = []
        suggestions = []
        similar = []
        versions = []
        artistTracks = []
        artistMatch = false
        seed = nil
        people = []
        searchSeq += 1
        let seq = searchSeq
        task = Task { await fetch(trimmed, seq: seq) }
    }

    private func fetch(_ text: String, seq: Int) async {
        searching = true
        defer { searching = false }
        // People first: fire alongside the song search so the People
        // section is there when songs land, not after them.
        let peopleQuery = text.hasPrefix("@") ? String(text.dropFirst()) : text
        Task {
            let hits = (try? await API.shared.peopleSearch(peopleQuery)) ?? []
            guard seq == searchSeq else { return }
            // Exact handle first, then the server's order.
            people = hits.sorted {
                ($0.username.lowercased() == peopleQuery.lowercased() ? 0 : 1)
                    < ($1.username.lowercased() == peopleQuery.lowercased() ? 0 : 1)
            }
        }
        do {
            // (dt/150) Two-step: the main search passes similar=0 so
            // results arrive fast (~0.66s); "Because of this" is fetched
            // separately for the seed and fills in after.
            let payload = try await API.shared.search(peopleQuery, similar: false)
            guard !Task.isCancelled else { return }
            // (du/151) A newer query has already been issued: this
            // response is stale. Drop it instead of overwriting the
            // newer results with the old query's songs.
            guard seq == searchSeq else { return }
            results = payload.results
            ImageStore.shared.prefetch(
                payload.results.prefix(20).map { $0.artURL(size: 240) })
            similar = []
            versions = payload.versions
            artistTracks = payload.artistTracks
            artistMatch = payload.artistMatch
            seed = payload.seed
            if let seedId = payload.seed?.id {
                Task {
                    if let items = try? await API.shared.similar(trackId: seedId) {
                        guard !Task.isCancelled else { return }
                        // Only fill in if this is still the latest search.
                        if self.seed?.id == seedId, seq == self.searchSeq {
                            similar = items
                        }
                    }
                }
            }
            if !recent.contains(text) {
                recent = [text] + recent.prefix(7)
                UserDefaults.standard.set(recent, forKey: "themis.recentSearches")
            }
        } catch {
            // A cancelled search is the debounce doing its job (the user
            // typed another character), not a failure. Showing it as
            // "cancelled" is what made real songs look unfindable.
            if Task.isCancelled { return }
            if (error as? URLError)?.code == .cancelled { return }
            self.error = error.localizedDescription
        }
    }
}

/// A push destination on the Search tab's bound path. Pushing through the
/// path (not a plain NavigationLink destination) is what makes
/// nav.searchPath non-empty, which is what hides the floating search field
/// while an artist page is open.
struct SearchRoute: Hashable {
    let artist: String
    init(artist: String) { self.artist = artist.themisArtist }
}

/// A genre's own page, opened from a browse card.
struct GenreRoute: Hashable {
    let genre: String
}

/// A genre station: the server's /genre/station returns the genre's
/// most-played tracks plus YouTube Music's genre results, so this is a
/// real page of songs to play — not a text search for the genre word.
struct GenreStationView: View {
    let genre: String
    @Environment(\.dismiss) private var dismiss
    @State private var player = Player.shared
    @State private var tracks: [Track] = []
    @State private var loading = true
    @State private var error: String?

    private var title: String {
        genre.split(separator: " ", omittingEmptySubsequences: false)
            .map { w in w.prefix(1).uppercased() + String(w.dropFirst()) }
            .joined(separator: " ")
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.themis(24, weight: .bold))
                            .foregroundStyle(Theme.text)
                        Text(loading ? "Loading..." : "\(tracks.count) tracks")
                            .font(.themis(14))
                            .foregroundStyle(Theme.dim)
                    }
                    Spacer()
                    if !loading && error == nil {
                        Button {
                            Task {
                                do {
                                    let saved = try await API.shared.genrePlaylist(genre: genre)
                                    ToastCenter.shared.show("Saved \(saved.name) — new songs arrive daily.")
                                } catch {
                                    ToastCenter.shared.show("Could not save this genre.")
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                WebIcon(name: .add, size: 15)
                                Text("Save")
                                    .font(.themis(14, weight: .bold))
                            }
                            .foregroundStyle(Theme.bg)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 6)
                if loading {
                    SkeletonTracks(count: 8)
                } else if let error {
                    ErrorNote(message: error) { Task { await load() } }
                } else if tracks.isEmpty {
                    Text("No songs in this genre yet.")
                        .font(.themis(14))
                        .foregroundStyle(Theme.dim)
                        .padding(.horizontal, 16)
                } else {
                    ForEach(tracks) { track in
                        TrackRow(track: track,
                                 playing: player.current?.id == track.id,
                                 showDuration: false) {
                            hideKeyboard()
                            player.playSingle(track)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
        }
        .screenBackground()
        .contentMargins(.top, 58, for: .scrollContent)
        .contentMargins(.bottom, Theme.dockContentInset, for: .scrollContent)
        .navigationBarTitleDisplayMode(.inline)
        // No forced toolbar visibility: iOS 26 renders a second bar/back (build 124 audit).
        .pushedDetailChrome()
        .task { await load() }
    }

    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            var seen = Set<String>()
            tracks = try await API.shared.genreStation(genre: genre)
                .filter { seen.insert($0.id).inserted }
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
        NavigationLink(value: SearchRoute(artist: name)) {
            HStack(spacing: 13) {
                ZStack {
                    Circle().fill(Theme.surfaceHi)
                    if let artURL {
                        Artwork(url: artURL)
                    } else {
                        Text(String(name.prefix(1)).uppercased())
                            .font(.themis(18, weight: .bold))
                            .foregroundStyle(Theme.dim)
                    }
                }
                .frame(width: 56, height: 56)
                .clipShape(Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text(name)
                        .font(.themis(16, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text("Artist · open profile" + (count > 1 ? " · \(count) songs" : ""))
                        .font(.themis(12))
                        .foregroundStyle(Theme.dim)
                }
                Spacer(minLength: 6)
                WebIcon(name: .chevron_forward, size: 12)
                    .foregroundStyle(Theme.dim)
            }
            .padding(12)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainHit())
    }
}
