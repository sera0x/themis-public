import SwiftUI

struct LibraryView: View {
    @State private var session = Session.shared
    @State private var payload: LibraryPayload?
    @State private var loading = true
    @State private var error: String?
    @State private var section: Section = .playlists
    @State private var nav = Navigation.shared
    @State private var showTaste = false
    @State private var showDownloads = false
    @State private var downloads = DownloadStore.shared
    @State private var connectivity = Connectivity.shared
    @State private var showJoin = false
    @State private var showArtist = false
    @State private var showTransfer = false
    @State private var opened: PlaylistSummary?
    /// Bundle 176: list/grid choice is remembered across launches.
    @AppStorage("libraryGridMode") private var gridMode = true
    @State private var showImport = false
    @State private var showNew = false
    @State private var newName = ""
    @State private var smartLists: [SmartList] = []
    /// First-track art for smart lists whose summary cover is nil
    /// (Rediscover/Liked lately): generated covers are only for
    /// playlists with NO image, so a nil summary must not claim
    /// no-image when its tracks have art.
    @State private var smartCoverFallback: [String: URL] = [:]
    @State private var smartOpened: SmartList?
    @State private var albums: [AlbumSummary] = []
    /// Bundle 185 (Excel, build184 "No albums yet"): albums load
    /// state is explicit. Before, one silent try? chain in
    /// loadExtras() ran once on appear; any failure (or the fetch
    /// still being in flight) left albums == [] and the tab
    /// claimed "No albums yet" forever -- pull-to-refresh and
    /// library changes never refetched albums. Loading / failed /
    /// genuinely-empty are now three different screens, and a
    /// failed or never-run load retries when the tab opens.
    @State private var albumsState: AlbumsState = .idle
    enum AlbumsState { case idle, loading, loaded, failed }
    @State private var openedAlbum: Release?
    /// Card whose queue is being fetched after its play disc was
    /// tapped ("playlist:<id>" / "smart:<key>"), so the disc spins
    /// instead of the tap looking dead on mobile data.
    @State private var playingCard: String?
    @State private var player = Player.shared

    private var allPlaylists: [PlaylistSummary] {
        var seen = Set<String>()
        return ((payload?.playlists ?? []) + (payload?.shared ?? []))
            .filter { seen.insert($0.id).inserted }
    }

    enum Section: String, CaseIterable { case playlists = "Playlists", albums = "Albums", liked = "Liked", artists = "Artists" }

    /// Bundle 177: 3 columns, 12pt gutter -> ~119pt cover at 414pt
    /// (Spotify measured 117pt; bundle176 2-col was ~184pt).
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    libraryHeader
                    sectionChips

                    // Bundle 176: Playlists is playlists only. Albums
                    // (incl. Singles & EPs) live under their own chip,
                    // followed artists under Artists -- nothing stacks
                    // under Playlists any more. Shared playlists are
                    // already inside allPlaylists, so they stay here.
                    switch section {
                    case .playlists: playlistsContent
                    case .albums: albumsSection
                    case .liked: likedSection
                    case .artists: artistsSection
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8).padding(.bottom, 76)
            }
            .screenBackground()
            .themisPullRefresh(topPadding: 62) { await load(); await loadAlbums() }
            .scrollDismissesKeyboard(.interactively)
            .contentMargins(.top, 58, for: .scrollContent)
            .contentMargins(.bottom, Theme.dockContentInset, for: .scrollContent)
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar) // root bar stays (hidden root = double bar on pushes, b124-128)
            // No root backHidden: build 126/127 shots proved it creates a second bar on pushes.
            .navigationDestination(item: $opened) { playlist in
                // Liked opened from the list row keeps isLiked
                // (newest-first order + liked header), same as
                // the grid hero's NavigationLink.
                PlaylistView(playlistId: playlist.id, fallbackName: playlist.name,
                             isLiked: playlist.id == payload?.liked?.id)
            }
            .navigationDestination(item: $openedAlbum) { release in
                ReleaseView(release: release, artistTracks: [])
            }
            .navigationDestination(isPresented: $showTransfer) {
                ImportPlaylistsView { bump() }
            }
            .sheet(isPresented: $showDownloads) {
            DownloadsView().sheetMiniPlayer()
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showTaste) {
                // TasteMatchView carries no stack of its own (it is
                // pushed from Profile); the sheet supplies one.
                NavigationStack {
                    TasteMatchView { bump() }
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") { showTaste = false }
                            }
                        }
                }
                .sheetMiniPlayer()
            }
            .sheet(isPresented: $showImport) {
                // Same: Import is pushed from Library too, so the
                // sheet supplies the stack + Done (it had neither:
                // no title bar, swipe-down was the only way out).
                NavigationStack {
                    ImportPlaylistsView { bump() }
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") { showImport = false }
                            }
                        }
                }
                .sheetMiniPlayer()
            }
            .sheet(item: $smartOpened) { smart in
                SmartPlaylistView(smart: smart).sheetMiniPlayer()
            }
            .alert("New playlist", isPresented: $showNew) {
                TextField("Name", text: $newName)
                Button("Create") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return }
                    newName = ""
                    Task {
                        if let created = try? await API.shared.createPlaylist(name: name) {
                            await load()
                            opened = created
                        }
                    }
                }
                Button("Cancel", role: .cancel) { newName = "" }
            }
            .sheet(isPresented: $showJoin) {
                CollabJoinView { playlist in
                    bump()
                    opened = playlist
                }
            }
            .sheet(isPresented: $showArtist) {
                ArtistMixView { playlist in
                    bump()
                    opened = playlist
                }
            }
        }
        .task { if payload == nil { await load() } }
        .task { await loadExtras() }
        .onChange(of: nav.libraryVersion) { _, _ in
            // Likes changed: albums derive from liked songs, so
            // they refetch with the library (build184 never did).
            Task { await load(); await loadAlbums() }
        }
        .onChange(of: section) { _, newSection in
            // Opening Albums retries a load that failed or never
            // ran, instead of showing a stale empty claim.
            if newSection == .albums, albumsState == .idle || albumsState == .failed {
                Task { await loadAlbums() }
            }
        }
    }

    /// Bundle 176 header: 24/700 title, list/grid toggle, and ONE
    /// "+" menu holding every create/import action (the old row of
    /// five action pills is gone).
    private var libraryHeader: some View {
        HStack(spacing: 4) {
            Text("Your Library")
                .font(.themis(22, weight: .medium))
                .foregroundStyle(Theme.text)
            Spacer(minLength: 8)
            // Bundle 185: ONE remembered gridMode drives all four
            // tabs (Playlists/Albums/Liked/Artists). Build184 only
            // Playlists read it -- on Artists the icon flipped and
            // the rows stayed a list.
            Button { withAnimation(.easeInOut(duration: 0.18)) { gridMode.toggle() } } label: {
                WebIcon(name: gridMode ? .list : .albums, size: 24)
                    .foregroundStyle(Theme.dim)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
            .accessibilityLabel(gridMode ? "Show as list" : "Show as grid")
            Menu {
                Button { showNew = true } label: {
                    Label { Text("New playlist") } icon: { WebIcon(name: .add, size: 20) }
                }
                Button { showImport = true } label: {
                    Label { Text("Import") } icon: { WebIcon(name: .download_outline, size: 20) }
                }
                Button { showJoin = true } label: {
                    Label { Text("Join a playlist") } icon: { WebIcon(name: .person_add, size: 20) }
                }
                Button { showArtist = true } label: {
                    Label { Text("Artist playlist") } icon: { WebIcon(name: .sparkles_outline, size: 20) }
                }
                Button { showTransfer = true } label: {
                    Label { Text("Transfer music") } icon: { WebIcon(name: .sync, size: 20) }
                }
            } label: {
                WebIcon(name: .add, size: 24)
                    .foregroundStyle(Theme.text)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Create or import")
        }
        .padding(.horizontal, Theme.margin)
    }

    /// Bundle 183: all four tabs in ONE fixed stacked toggle row
    /// (no horizontal scroll, nothing off-screen): #1a1a1a container
    /// r10, equal-width 36pt segments r8 on #242424, selected white
    /// fill / black text, no outline. 13pt labels fit iPhone width
    /// (Playlists is the longest at ~63pt in an ~81pt segment).
    private var sectionChips: some View {
        HStack(spacing: 4) {
            ForEach(Section.allCases, id: \.self) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { section = item }
                } label: {
                    Text(item.rawValue)
                        .font(.themis(13, weight: .medium))
                        .foregroundStyle(section == item ? Color.black : Theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(section == item ? Color.white : Theme.surfaceHi,
                                    in: RoundedRectangle(cornerRadius: Theme.chipRadius, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
                .accessibilityIdentifier("library_chip_\(item.rawValue.lowercased())")
                .accessibilityAddTraits(section == item ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Theme.surface,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, Theme.margin)
    }

    // MARK: - Stage 4 sections


    /// Albums derive from liked songs (no saved-albums endpoint or
    /// LibraryPayload field exists server-side for the client;
    /// liking an album likes its songs). Empty is only claimed
    /// after a successful load, and says WHY plus what to do.
    @ViewBuilder
    private var albumsSection: some View {
        if albums.isEmpty {
            switch albumsState {
            case .idle, .loading:
                if gridMode {
                    SkeletonGrid(count: 6)
                } else {
                    SkeletonTracks(count: 6)
                }
            case .failed:
                ErrorNote(message: "Your albums could not be loaded. Check your connection and try again.") {
                    Task { await loadAlbums() }
                }
            case .loaded:
                if (payload?.liked?.count ?? 0) > 0 {
                    // Liked songs exist but none carry an album
                    // name, so there is nothing honest to group.
                    emptyWithAction(
                        "No album names on your liked songs yet",
                        detail: "Albums here are grouped from the album on each liked song. Your liked songs are safe in Liked.",
                        actionTitle: "Open Liked songs"
                    ) { section = .liked }
                } else {
                    emptyWithAction(
                        "No albums yet",
                        detail: "Like songs and their albums will show up here.",
                        actionTitle: "Open Liked songs"
                    ) { section = .liked }
                }
            }
        } else if gridMode {
            albumGrid(title: "Albums", albums: albums.filter(\.isAlbum))
            albumGrid(title: "Singles & EPs", albums: albums.filter { !$0.isAlbum })
        } else {
            albumList(title: "Albums", albums: albums.filter(\.isAlbum))
            albumList(title: "Singles & EPs", albums: albums.filter { !$0.isAlbum })
        }
    }

    /// List-mode albums: same 48pt-cover / 64pt-pitch row as the
    /// Playlists list, cover + name + artist + liked-song count.
    private func albumList(title: String, albums: [AlbumSummary]) -> some View {
        Group {
            if !albums.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.themis(18, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, Theme.margin)
                    LazyVStack(spacing: 0) {
                        ForEach(albums) { album in
                            libraryRow(title: album.name,
                                       meta: "\(album.artist) · \(album.tracks.count) liked song\(album.tracks.count == 1 ? "" : "s")") {
                                Artwork(url: album.cover)
                                    .clipShape(RoundedRectangle(cornerRadius: Theme.rowCoverRadius, style: .continuous))
                            } action: { openedAlbum = album.release }
                        }
                    }
                    .padding(.horizontal, Theme.margin)
                }
            }
        }
    }

    private func emptyWithAction(_ title: String, detail: String,
                                 actionTitle: String,
                                 action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.themis(16, weight: .medium))
                .foregroundStyle(Theme.text)
            Text(detail)
                .font(.themis(13))
                .foregroundStyle(Theme.dim)
            Button(actionTitle, action: action)
                .font(.themis(13, weight: .bold))
                .foregroundStyle(Theme.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.margin)
        .padding(.top, 24)
    }

    private func albumGrid(title: String, albums: [AlbumSummary]) -> some View {
        Group {
            if !albums.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.themis(18, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, Theme.margin)
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(albums) { album in
                            Button {
                                openedAlbum = album.release
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    GeometryReader { geo in
                                        Artwork(url: album.cover)
                                        .frame(width: geo.size.width, height: geo.size.width)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                    .aspectRatio(1, contentMode: .fit)
                                    Text(album.name)
                                        .font(.themis(13, weight: .medium))
                                        .foregroundStyle(Theme.text)
                                        .lineLimit(1)
                                    Text(album.artist)
                                        .font(.themis(12))
                                        .foregroundStyle(Theme.dim)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(PlainHit())
                        }
                    }
                    .padding(.horizontal, Theme.margin)
                }
            }
        }
    }

    private func loadExtras() async {
        if let lists = try? await API.shared.smart() {
            smartLists = lists
            for smart in lists where (smart.cover ?? "").isEmpty {
                if let detail = try? await API.shared.smartPlaylist(key: smart.key),
                   let art = detail.items.first(where: { $0.isPlayable })?.artURL(size: 480) {
                    smartCoverFallback[smart.key] = art
                }
            }
        }
        await loadAlbums()
    }

    /// Bundle 185: albums = liked songs grouped by album name
    /// (GET /library for the liked playlist id, then
    /// GET /playlists/<liked-id> for its tracks). Reuses the
    /// already-loaded payload instead of refetching /library --
    /// one less request that can silently kill the tab -- and a
    /// failure lands in .failed (retry on tab open / pull /
    /// Try again), never in a fake "No albums yet". Albums
    /// already on screen survive a failed refresh.
    private func loadAlbums() async {
        guard albumsState != .loading else { return }
        albumsState = .loading
        do {
            let liked: PlaylistSummary?
            if let payload {
                liked = payload.liked
            } else {
                let lib = try await API.shared.library()
                payload = lib
                liked = lib.liked
            }
            guard let liked else {
                albums = []
                albumsState = .loaded
                return
            }
            let detail = try await API.shared.playlist(id: liked.id)
            albums = AlbumSummary.group(detail.items)
            albumsState = .loaded
        } catch {
            albumsState = .failed
        }
    }

    private func bump() {
        // Bundle 176: no "library up to date" banner -- a successful
        // import/transfer just refreshes; failures surface as errors.
        Task { await load() }
    }

    /// The play disc on a playlist card: fetch its tracks and play
    /// them as the queue, without opening the page first. A failed
    /// or empty fetch says so -- never a dead tap.
    /// newestFirst is for the Liked Songs hero disc only: its queue
    /// starts at the most recently liked song, matching the Liked
    /// Songs page (build 165). Regular playlists play in authored
    /// order.
    private func playPlaylist(_ playlist: PlaylistSummary,
                              newestFirst: Bool = false) {
        let card = "playlist:\(playlist.id)"
        guard playingCard == nil else { return }
        playingCard = card
        Task {
            defer { playingCard = nil }
            do {
                let detail = try await API.shared.playlist(id: playlist.id)
                let tracks = PlaylistView.displayOrder(
                    detail.items.filter { $0.isPlayable },
                    isLiked: newestFirst)
                if tracks.isEmpty {
                    ToastCenter.shared.show("No songs in \(playlist.name) yet.")
                } else {
                    player.play(tracks, startAt: 0)
                }
            } catch {
                ToastCenter.shared.show("Could not play \(playlist.name).")
            }
        }
    }

    private func playSmart(_ smart: SmartList) {
        let card = "smart:\(smart.key)"
        guard playingCard == nil else { return }
        playingCard = card
        Task {
            defer { playingCard = nil }
            do {
                let detail = try await API.shared.smartPlaylist(key: smart.key)
                var tracks = detail.items.filter { $0.isPlayable }
                // Bundle198 Rediscover empty fix: client songs
                // fallback instead of a dead toast.
                if tracks.isEmpty { tracks = await SmartFallback.songs() }
                if tracks.isEmpty {
                    ToastCenter.shared.show("No songs in \(smart.name) yet.")
                } else {
                    player.play(tracks, startAt: 0)
                }
            } catch {
                ToastCenter.shared.show("Could not play \(smart.name).")
            }
        }
    }

    // MARK: - Sections

    /// The Downloads tile, pulled out of the playlists grid so the
    /// loading and error branches can show it too. Offline, the
    /// library call fails and the grid used to show only an error --
    /// the only way to reach downloaded songs was the "you are
    /// offline" popup. Downloads is fully local (DownloadStore loads
    /// index.json from disk, no network), so the tile is always usable.
    @ViewBuilder
    private var downloadsTile: some View {
        // Downloads: the offline playlist. Always first after
        // Taste Match, so it is there when the internet is not.
        // It shows as a normal playlist tile: the first
        // downloaded song's cover, not a generic icon.
        Button { showDownloads = true } label: {
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { geo in
                    if let first = downloads.downloaded.first,
                       let art = API.artURL(videoId: first.videoId, size: 640) {
                        Artwork(url: art)
                            .frame(width: geo.size.width, height: geo.size.width)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                            .fill(Theme.surfaceHi)
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(
                                WebIcon(name: .download_outline, size: 24)
                                    .foregroundStyle(Theme.text)
                            )
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                Text("Downloads")
                    .font(.themis(13, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(downloads.downloaded.isEmpty ? "Songs for offline" : "\(downloads.downloaded.count) song\(downloads.downloaded.count == 1 ? "" : "s") on this iPhone")
                    .font(.themis(12))
                    .foregroundStyle(Theme.dim)
            }
        }
        .buttonStyle(PlainHit())
        .accessibilityIdentifier("downloads-tile")
    }

    /// Grid (3 columns) or list (cover 48, 64pt pitch), remembered
    /// via @AppStorage. Offline/error keep the grid branch, which
    /// owns the always-usable Downloads tile.
    @ViewBuilder
    private var playlistsContent: some View {
        if loading, !gridMode, !connectivity.isOffline {
            // List mode loads as a list skeleton, not a grid flash.
            // (Offline/error keep the grid branch: it owns the
            // always-usable Downloads tile.)
            SkeletonTracks(count: 6)
        } else if gridMode || loading || error != nil {
            playlistsGrid
        } else {
            playlistsList
        }
    }

    private var playlistsList: some View {
        LazyVStack(spacing: 0) {
            libraryRow(title: "Taste match", meta: "Compare with a friend") {
                RoundedRectangle(cornerRadius: Theme.rowCoverRadius, style: .continuous)
                    .fill(Theme.surfaceHi)
                    .overlay(ZStack {
                                Circle().stroke(Color.white, lineWidth: 2)
                                    .frame(width: 26, height: 26).offset(x: -8)
                                Circle().stroke(Theme.faint, lineWidth: 2)
                                    .frame(width: 26, height: 26).offset(x: 8)
                            })
            } action: { showTaste = true }
            libraryRow(title: "Downloads",
                       meta: downloads.downloaded.isEmpty ? "Songs for offline" : "\(downloads.downloaded.count) song\(downloads.downloaded.count == 1 ? "" : "s") on this iPhone") {
                if let first = downloads.downloaded.first,
                   let art = API.artURL(videoId: first.videoId, size: 320) {
                    Artwork(url: art)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.rowCoverRadius, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: Theme.rowCoverRadius, style: .continuous)
                        .fill(Theme.surfaceHi)
                        .overlay(WebIcon(name: .download_outline, size: 24).foregroundStyle(Theme.text))
                }
            } action: { showDownloads = true }
            ForEach(smartLists) { smart in
                libraryRow(title: smart.name, meta: smart.sub ?? "\(smart.count) tracks",
                           onPlay: { playSmart(smart) }) {
                    PlaylistCoverView(
                        seed: smart.key.isEmpty ? smart.name : smart.key,
                        artURLs: [API.mediaURL(smart.cover) ?? smartCoverFallback[smart.key]],
                        cornerRadius: Theme.rowCoverRadius,
                        coverTitle: smart.name, coverSub: smart.sub)
                } action: { smartOpened = smart }
            }
            ForEach(allPlaylists) { playlist in
                libraryRow(title: playlist.name, meta: "\(playlist.count) songs",
                           onPlay: { playPlaylist(playlist) }) {
                    PlaylistCoverView(
                        seed: playlist.id.isEmpty ? playlist.name : playlist.id,
                        artURLs: [API.mediaURL(playlist.cover)],
                        uploadedURL: PlaylistCoverView.uploadedCoverURL(playlist.cover),
                        preset: playlist.preset,
                        cornerRadius: Theme.rowCoverRadius)
                } action: { opened = playlist }
            }
        }
        .padding(.horizontal, Theme.margin)
    }

    /// One Library list row: 48pt cover, 64pt pitch, title 15/500,
    /// meta 13/400 #AAA (bundle 177 density tokens).
    private func libraryRow<Cover: View>(title: String, meta: String,
                                         onPlay: (() -> Void)? = nil,
                                         @ViewBuilder cover: () -> Cover,
                                         action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Button(action: action) {
                HStack(spacing: 12) {
                    cover()
                        .frame(width: Theme.libraryCover, height: Theme.libraryCover)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.themis(16, weight: .medium))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Text(meta)
                            .font(.themis(14))
                            .foregroundStyle(Theme.dim)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
            if let onPlay {
                Button(action: onPlay) {
                    WebIcon(name: .play24, size: 20)
                        .foregroundStyle(Theme.dim)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
                .accessibilityLabel("Play \(title)")
            }
        }
        .frame(height: Theme.libraryPitch)
    }

    @ViewBuilder
    private var playlistsGrid: some View {
        if loading {
            if connectivity.isOffline {
                // Offline the library call never returns, so the grid
                // would sit on skeletons: show the Downloads tile
                // instead -- it is fully local and always works.
                LazyVGrid(columns: columns, spacing: 14) {
                    downloadsTile
                }
                Text("You're offline — your downloaded songs are above.")
                    .font(.themis(13))
                    .foregroundStyle(Theme.dim)
                    .padding(.top, 12)
            } else {
                SkeletonGrid(count: 6)
            }
        } else if let error {
            LazyVGrid(columns: columns, spacing: 14) {
                downloadsTile
            }
            ErrorNote(message: error) { Task { await load() } }
        } else {
            // Taste Match is always first in the grid, even with no
            // playlists yet, so it is never hidden by an empty library.
            LazyVGrid(columns: columns, spacing: 14) {
                // Spotify-style: Taste Match lives in the Playlists grid as
                // a card, not in Settings and not as a pill above the grid.
                Button { showTaste = true } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        // Bundle 182: taste tile #242424, white icon
                        // (was a solid white tile in the grid).
                        RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                            .fill(Theme.surfaceHi)
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(ZStack {
                                Circle().stroke(Color.white, lineWidth: 2)
                                    .frame(width: 26, height: 26).offset(x: -8)
                                Circle().stroke(Theme.faint, lineWidth: 2)
                                    .frame(width: 26, height: 26).offset(x: 8)
                            })
                        Text("Taste match")
                            .font(.themis(13, weight: .medium))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Text("Compare with a friend")
                            .font(.themis(12))
                            .foregroundStyle(Theme.dim)
                    }
                }
                .buttonStyle(PlainHit())
                downloadsTile
                ForEach(smartLists) { smart in
                    VStack(alignment: .leading, spacing: 6) {
                        ZStack(alignment: .bottomTrailing) {
                            Button { smartOpened = smart } label: {
                                GeometryReader { geo in
                                    PlaylistCoverView(
                                        seed: smart.key.isEmpty ? smart.name : smart.key,
                                        artURLs: [API.mediaURL(smart.cover) ?? smartCoverFallback[smart.key]],
                                        coverTitle: smart.name, coverSub: smart.sub)
                                    .frame(width: geo.size.width, height: geo.size.width)
                                }
                                .aspectRatio(1, contentMode: .fit)
                            }
                            .buttonStyle(PlainHit())
                            CoverPlayButton(busy: playingCard == "smart:\(smart.key)") {
                                playSmart(smart)
                            }
                            .padding(6)
                        }
                        Button { smartOpened = smart } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(smart.name)
                                    .font(.themis(13, weight: .medium))
                                    .foregroundStyle(Theme.text)
                                    .lineLimit(1)
                                Text(smart.sub ?? "\(smart.count) tracks")
                                    .font(.themis(12))
                                    .foregroundStyle(Theme.dim)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainHit())
                    }
                }
                ForEach(allPlaylists) { playlist in
                    PlaylistTile(playlist: playlist,
                                 playBusy: playingCard == "playlist:\(playlist.id)",
                                 onOpen: { opened = playlist },
                                 onPlay: { playPlaylist(playlist) })
                }
            }
            .padding(.horizontal, Theme.margin)
        }
    }

    /// Bundle 185: Liked honors the toggle too -- grid keeps the
    /// hero card, list renders the same row shape as Playlists
    /// list (heart plate, name, count, play). One collection, two
    /// honest renderings; the toggle is never a dead icon.
    @ViewBuilder
    private var likedSection: some View {
        if let liked = payload?.liked {
            if gridMode {
                NavigationLink {
                    PlaylistView(playlistId: liked.id, fallbackName: liked.name, isLiked: true)
                } label: {
                    LikedHero(playlist: liked)
                }
                .buttonStyle(PlainHit())
                .overlay(alignment: .trailing) {
                    CoverPlayButton(busy: playingCard == "playlist:\(liked.id)") {
                        playPlaylist(liked, newestFirst: true)
                    }
                    .padding(.trailing, 46)
                }
                .padding(.horizontal, Theme.margin)
            } else {
                LazyVStack(spacing: 0) {
                    libraryRow(title: liked.name,
                               meta: "\(liked.count) song\(liked.count == 1 ? "" : "s")",
                               onPlay: { playPlaylist(liked, newestFirst: true) }) {
                        GradientCover(key: "liked")
                            .clipShape(RoundedRectangle(cornerRadius: Theme.rowCoverRadius, style: .continuous))
                            .overlay(WebIcon(name: .heart, size: 20).foregroundStyle(.white))
                    } action: {
                        // libraryRow is button-driven (no NavigationLink);
                        // reuse the playlist destination the grid uses.
                        opened = liked
                    }
                }
                .padding(.horizontal, Theme.margin)
            }
        } else if loading {
            SkeletonBlock(height: 108, radius: Theme.cardRadius, fill: Theme.surface)
                .padding(.horizontal, Theme.margin)
                .shimmer()
        } else {
            empty("Nothing liked yet")
        }
    }

    /// Bundle 185 (Excel, build184): Artists honors the toggle.
    /// Grid = 3 columns of round art + name + "Artist"; list =
    /// the rows below. Build184 always rendered the list, so the
    /// toggle icon flipped and nothing moved.
    @ViewBuilder
    private var artistsSection: some View {
        let follows = payload?.follows ?? []
        if follows.isEmpty {
            empty("No followed artists")
        } else if gridMode {
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(follows, id: \.name) { follow in
                    NavigationLink {
                        ArtistView(name: follow.name)
                    } label: {
                        VStack(spacing: 6) {
                            GeometryReader { geo in
                                FollowAvatar(name: follow.name, image: follow.image,
                                             size: geo.size.width)
                            }
                            .aspectRatio(1, contentMode: .fit)
                            Text(follow.name)
                                .font(.themis(13, weight: .medium))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                            Text("Artist")
                                .font(.themis(12))
                                .foregroundStyle(Theme.dim)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainHit())
                }
            }
            .padding(.horizontal, Theme.margin)
        } else {
            VStack(spacing: 0) {
                ForEach(follows, id: \.name) { follow in
                    NavigationLink {
                        ArtistView(name: follow.name)
                    } label: {
                        HStack(spacing: 10) {
                            FollowAvatar(name: follow.name, image: follow.image)
                            Text(follow.name)
                                .font(.themis(14))
                                .foregroundStyle(Theme.text)
                            Spacer()
                            WebIcon(name: .chevron_forward, size: 12)
                                .foregroundStyle(Theme.dim)
                        }
                        .padding(.horizontal, Theme.margin)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainHit())
                    Divider().overlay(Theme.hairline).padding(.leading, 66)
                }
            }
        }
    }

    private func empty(_ message: String) -> some View {
        Text(message)
            .font(.themis(14))
            .foregroundStyle(Theme.dim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.margin)
            .padding(.top, 24)
    }

    private func load() async {
        loading = payload == nil
        error = nil
        do {
            payload = try await API.shared.library()
        } catch APIError.unauthorized {
            session.signOut()
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

/// Bundle201 (Excel: Library Artists circles blank -- emme,
/// EBTG, DC, jnhygs): fallback chain artist image -> top
/// track cover -> initial, with a retry, never a blank disc.
/// The old code fed the raw server string to URL(string:) --
/// a relative /artwork path has no host, every load failed,
/// and Artwork had no placeholder initial, so the circle sat
/// blank. API.mediaURL resolves relative + dkit-host paths.
private struct FollowAvatar: View {
    let name: String
    let image: String
    /// 40pt in list rows; full column width in the Artists grid.
    var size: CGFloat = 40
    @State private var resolved: UIImage?

    private var displayImage: UIImage? {
        if let resolved { return resolved }
        return ImageStore.shared.cachedImage(for: API.mediaURL(image))
    }

    var body: some View {
        ZStack {
            if let displayImage {
                Image(uiImage: displayImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
            } else {
                letter
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task(id: name + "|" + image) {
            resolved = nil
            // 1) The artist image the server sent.
            if let hit = await ImageStore.shared.firstImage(
                candidates: [API.mediaURL(image)], deadline: 6) {
                if !Task.isCancelled { resolved = hit }
                return
            }
            // 2) Top track cover from the artist page payload
            //    (its image first, then the lead track's art).
            if let detail = try? await API.shared.artist(name) {
                let top = detail.tracks.first
                if let hit = await ImageStore.shared.firstImage(
                    candidates: [API.mediaURL(detail.image?.absoluteString), top?.artURL(size: 480)]
                        + (top?.artFallbacks ?? []),
                    deadline: 6) {
                    if !Task.isCancelled { resolved = hit }
                    return
                }
            }
            // 3) One retry of the artist image after a beat --
            //    a cold /artwork fill can 404 first, then land.
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if Task.isCancelled { return }
            if let hit = await ImageStore.shared.firstImage(
                candidates: [API.mediaURL(image)], deadline: 6),
               !Task.isCancelled {
                resolved = hit
            }
            // 4) Still nothing: the initial letter stays.
        }
    }

    private var letter: some View {
        Circle()
            .fill(Theme.surfaceHi)
            .frame(width: size, height: size)
            .overlay(
                Text(String(name.prefix(1)).uppercased())
                    .font(.themis(max(16, size * 0.4), weight: .bold))
                    .foregroundStyle(Theme.text)
            )
    }
}

struct PlaylistTile: View {
    let playlist: PlaylistSummary
    var playBusy: Bool = false
    var onOpen: () -> Void = {}
    var onPlay: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Cover and its play disc are sibling buttons, never a
            // button nested in the card's button: the disc must play
            // without also opening the page.
            ZStack(alignment: .bottomTrailing) {
                Button(action: onOpen) {
                    // An explicit square frame: .aspectRatio(1, .fit) alone let a
                    // wide collage cover size the tile by its own width and cover
                    // the card beside it.
                    GeometryReader { geo in
                        PlaylistCoverView(
                            seed: playlist.id.isEmpty ? playlist.name : playlist.id,
                            artURLs: [API.mediaURL(playlist.cover)],
                            uploadedURL: PlaylistCoverView.uploadedCoverURL(playlist.cover),
                            preset: playlist.preset)
                            .frame(width: geo.size.width, height: geo.size.width)
                    }
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(alignment: .topTrailing) {
                        if playlist.collab {
                            WebIcon(name: .link, size: 10)
                                .foregroundStyle(.white)
                                .padding(6)
                                .background(.black.opacity(0.55), in: Circle())
                                .padding(7)
                        }
                    }
                }
                .buttonStyle(PlainHit())
                CoverPlayButton(busy: playBusy, action: onPlay)
                    .padding(8)
            }
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name)
                        .font(.themis(13, weight: .medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text("\(playlist.count) songs")
                        .font(.themis(12))
                        .foregroundStyle(Theme.dim)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
        }
    }
}

/// Liked Songs gets the one non-photographic treatment in the app: a white
/// gradient plate with the heart, so it reads as a system collection, not a
/// playlist with no cover.
struct LikedHero: View {
    let playlist: PlaylistSummary

    var body: some View {
        HStack(spacing: 16) {
            GradientCover(key: "liked")
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .overlay(
                    WebIcon(name: .heart, size: 30)
                        .foregroundStyle(.white)
                )
            VStack(alignment: .leading, spacing: 4) {
                Text(playlist.name)
                    .font(.themis(18, weight: .bold))
                    .foregroundStyle(Theme.text)
                Text("\(playlist.count) songs")
                    .font(.themis(13))
                    .foregroundStyle(Theme.dim)
            }
            Spacer()
            WebIcon(name: .chevron_forward, size: 13)
                .foregroundStyle(Theme.dim)
        }
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}

/// An album, grouped from the tracks of a playlist (the server has no album
/// list endpoint; the Liked Songs tracks carry the album names).
struct AlbumSummary: Identifiable {
    let id = UUID()
    let name: String
    let artist: String
    let cover: URL?
    let tracks: [Track]

    /// The server's rule: 1–2 tracks is a single, 3–6 an EP, 7+ an album.
    /// A one-song "album" is not an album.
    var isAlbum: Bool { tracks.count >= 7 }

    /// The release page for this card: the existing ReleaseView (cover,
    /// Play/Shuffle, track rows). The grid tap opens it; it never plays.
    var release: Release {
        let type = tracks.count >= 7 ? "Album" : (tracks.count >= 3 ? "EP" : "Single")
        return Release(name: name, type: type, count: tracks.count, cover: cover, items: tracks)
    }

    static func group(_ tracks: [Track]) -> [AlbumSummary] {
        var order: [String] = []
        var byAlbum: [String: [Track]] = [:]
        for track in tracks {
            let album = (track.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !album.isEmpty else { continue }
            // Bundle 185: key on album + artist (case-folded), so
            // same-named albums by different artists never merge
            // into one card credited to whoever came first, and
            // casing variants of one album stay one card. Display
            // name/artist come from the first track in the group.
            let key = album.lowercased() + "\u{1}" + track.artist.lowercased()
            if byAlbum[key] == nil { order.append(key) }
            byAlbum[key, default: []].append(track)
        }
        return order.compactMap { key in
            guard let list = byAlbum[key], let first = list.first else { return nil }
            let name = (first.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return AlbumSummary(name: name, artist: first.artist, cover: first.artURL(size: 320), tracks: list)
        }
    }
}

/// A smart playlist, opened exactly like a saved one.
struct SmartPlaylistView: View {
    let smart: SmartList
    @State private var player = Player.shared
    @State private var tracks: [Track] = []
    @State private var loading = true
    @State private var loadError: String?
    @State private var usingFallback = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 14) {
                        ZStack(alignment: .bottomTrailing) {
                            PlaylistCoverView(
                                seed: smart.key.isEmpty ? smart.name : smart.key,
                                artURLs: tracks.prefix(4).map { $0.artURL(size: 640) }
                                    + [API.mediaURL(smart.cover)],
                                coverTitle: smart.name, coverSub: smart.sub)
                                .frame(width: 96, height: 96)
                            CoverPlayButton(diameter: 38) {
                                guard !tracks.isEmpty else { return }
                                player.play(tracks, startAt: 0)
                            }
                            .offset(x: -6, y: 10)
                            .opacity(tracks.isEmpty ? 0.4 : 1)
                            .disabled(tracks.isEmpty)
                        }
                        .padding(.bottom, 10)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(smart.name)
                                .font(.themis(18, weight: .bold))
                                .foregroundStyle(Theme.text)
                                .lineLimit(2)
                            Text(smart.sub ?? "\(smart.count) tracks")
                                .font(.themis(13))
                                .foregroundStyle(Theme.dim)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Theme.margin)
                    .padding(.bottom, 8)
                    if usingFallback && !tracks.isEmpty {
                        Text("From your liked songs while \(smart.name) fills up.")
                            .font(.themis(13))
                            .foregroundStyle(Theme.dim)
                            .padding(.horizontal, Theme.margin)
                            .padding(.bottom, 8)
                    }
                    if loading {
                        SkeletonTracks(count: 6)
                    } else if tracks.isEmpty {
                        // Bundle 186: never a blank black sheet.
                        VStack(alignment: .leading, spacing: 10) {
                            Text(loadError ?? "No songs here yet.")
                                .font(.themis(15)).foregroundStyle(Theme.dim)
                            Button("Try again") { Task { await loadSmart() } }
                                .font(.themis(15, weight: .bold)).foregroundStyle(.white)
                        }
                        .padding(.horizontal, Theme.margin).padding(.top, 16)
                    } else {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                            Button {
                                player.play(tracks, startAt: index)
                            } label: {
                                HStack(spacing: 12) {
                                    Artwork(url: track.artURL(size: 160))
                                    .frame(width: 48, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(track.title)
                                            .font(.themis(15, weight: .medium))
                                            .foregroundStyle(Theme.text)
                                            .lineLimit(1)
                                        Text(track.artist)
                                            .font(.themis(13))
                                            .foregroundStyle(Theme.dim)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    WebIcon(name: .play24, size: 18)
                                        .foregroundStyle(Theme.dim)
                                }
                                .padding(.horizontal, Theme.margin)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PlainHit())
                            .trackMenu(track)
                        }
                    }
                }
                .padding(.vertical, 8).padding(.bottom, 76)
            }
            .screenBackground()
            .navigationTitle(smart.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await loadSmart() }
        }
    }

    private func loadSmart() async {
        loading = tracks.isEmpty
        do {
            let detail = try await API.shared.smartPlaylist(key: smart.key)
            tracks = detail.items.filter { $0.isPlayable }
            loadError = nil
        } catch {
            if tracks.isEmpty { loadError = "Could not load \(smart.name)." }
        }
        // Bundle198 Rediscover empty fix: never a blank sheet --
        // client songs fallback (liked -> feed -> trending),
        // labelled as fallback above the list.
        if tracks.isEmpty {
            let fallback = await SmartFallback.songs()
            if !fallback.isEmpty {
                tracks = fallback
                usingFallback = true
                loadError = nil
            }
        }
        loading = false
    }
}
