import SwiftUI

/// A playlist or Liked Songs: cover header, count and running time, Play and
/// Shuffle, then a numbered list. The header shrinks into the navigation bar as
/// the list scrolls, which is the layout the system Music app uses and the one
/// people already know how to read.
struct PlaylistView: View {
    let playlistId: String
    let fallbackName: String
    var isLiked: Bool = false
    /// CI screenshot proof only (-THEMIS_SEED_LIKED_ORDER, set by the
    /// UI test, never in normal use): canned tracks in server order
    /// (oldest liked first) so the newest-first display order and
    /// the search field size are provable without a seeded account.
    var seedTracks: [Track]? = nil

    /// Display order for a playlist payload. The server returns
    /// playlist rows ORDER BY position, added_at (oldest first) and
    /// Track carries no added-at date, so Liked Songs -- append-only,
    /// never hand-reordered -- is reversed here: the most recently
    /// liked song sits at the top (build 165; before, it sat at the
    /// bottom of a 335-song list). Regular playlists keep their
    /// authored order. Play/Shuffle/search all read `tracks`, so
    /// they follow this order too.
    static func displayOrder(_ items: [Track], isLiked: Bool) -> [Track] {
        isLiked ? Array(items.reversed()) : items
    }

    @State private var player = Player.shared
    @State private var nav = Navigation.shared
    @State private var tracks: [Track] = []
    @State private var query = ""
    @State private var name: String = ""
    @State private var loading = true
    @State private var error: String?
    @State private var wash: Color?
    @State private var showNowPlaying = false
    @State private var downloads = DownloadStore.shared
    @State private var connectivity = Connectivity.shared
    @State private var library = LibraryState.shared
    @State private var cover: String?
    @State private var preset: String?
    @State private var collabCode: String?
    @State private var owner = true
    @State private var canEdit = true
    @State private var showCover = false
    @State private var showInvite = false

    private var totalSeconds: Int {
        tracks.reduce(0) { $0 + ((($1.durationMs ?? 0) > 2000 ? ($1.durationMs ?? 0) : 0) / 1000) }
    }

    private var allTracksLiked: Bool {
        !tracks.isEmpty && tracks.allSatisfy { library.isLiked($0) }
    }

    /// The list as shown: the full playlist, or the songs matching the
    /// search. Search exists only on Liked Songs (and Downloads), so
    /// the field is only drawn there.
    private var filteredTracks: [Track] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return tracks }
        return tracks.filter {
            $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q)
        }
    }

    /// One artist only: every track names the same artist. A playlist
    /// like that carries no music art in the list; a mixed one shows
    /// each song's cover.
    private var isSingleArtist: Bool {
        let artists = Set(tracks.map { $0.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        return artists.count == 1 && !(artists.first ?? "").isEmpty
    }

    var body: some View {
        ZStack(alignment: .top) {
            ArtworkWash(color: wash)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header
                        .padding(.bottom, 10)

                    if loading {
                        SkeletonTracks(count: 9)
                            .padding(.top, 10)
                    } else if let error {
                        ErrorNote(message: error) { Task { await load() } }
                    } else {
                        if isLiked {
                            // Build 165: shorter search bar. It was
                            // 38pt tall and edge-to-edge (the only
                            // full-bleed element on the page); now
                            // 32pt and inset 18 to line up with the
                            // header and rows. Still a comfortable
                            // tap/type target.
                            HStack(spacing: 7) {
                                WebIcon(name: .search, size: 14)
                                    .foregroundStyle(Theme.dim)
                                TextField("Search Liked Songs", text: $query)
                                    .font(.themis(14))
                                    .foregroundStyle(Theme.text)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                if !query.isEmpty {
                                    Button { query = "" } label: {
                                        WebIcon(name: .close, size: 14)
                                            .foregroundStyle(Theme.dim)
                                    }
                                    .accessibilityLabel("Clear search")
                                }
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("liked-search-field")
                            .padding(.horizontal, 18)
                            .padding(.top, 2)
                            .padding(.bottom, 8)
                        }
                        if filteredTracks.isEmpty && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("No songs match \(query)")
                                .font(.themis(15))
                                .foregroundStyle(Theme.dim)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.top, 24)
                        }
                        ForEach(Array(filteredTracks.enumerated()), id: \.element.id) { offset, track in
                            PlaylistRow(index: offset + 1,
                                        track: track,
                                        playing: player.current?.id == track.id,
                                        showArt: !isSingleArtist) {
                                player.play(filteredTracks, startAt: offset)
                            }
                        }
                    }
                }
                // The floating mini player (56) + gap (8) + docked
                // tab bar (56 above the safe area) cover 120pt; 90pt of
                // bottom padding left the last tracks hidden behind them.
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, Theme.dockPageInset)
            }
            .scrollIndicators(.hidden)
        }
        .screenBackground()
        // Bundle 182: no inline nav title -- it duplicated the
        // header title directly under it. Back button only.
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        // No forced toolbar visibility: iOS 26 renders a second bar/back (build 124 audit).
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)

        .fullScreenCover(isPresented: $showNowPlaying) { NowPlayingView() }
        // Depth-counted push signal (build 104), replacing the
        // libraryPushed Bool that reset when another page was
        // pushed on top and let the chrome bleed back.
        .pushedDetailChrome(barBackground: false)
        .task { if tracks.isEmpty { await load() } }
    }

    /// First four distinct track covers, for the generated header
    /// cover (mosaic / film-strip weave them in; the other styles
    /// lead with the first).
    private var headerArtURLs: [URL?] {
        var seen = Set<String>()
        var urls: [URL?] = []
        for track in tracks {
            let key = track.videoId ?? track.id
            guard seen.insert(key).inserted else { continue }
            urls.append(track.artURL(size: 640))
            if urls.count == 4 { break }
        }
        if urls.isEmpty { urls = [API.mediaURL(cover)] }
        return urls
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    Group {
                        if let uploaded = PlaylistCoverView.uploadedCoverURL(cover) {
                            // The listener's own cover, plain, with the
                            // wash still sampled from it.
                            HeroArtwork(url: uploaded, size: 152, color: $wash)
                        } else {
                            PlaylistCoverView(
                                seed: playlistId.isEmpty ? fallbackName : playlistId,
                                artURLs: headerArtURLs,
                                preset: preset)
                        }
                    }
                    .frame(width: 152, height: 152)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 14)
                    // Bundle 182: no play disc on the cover -- it
                    // duplicated the Play pill below (Claude
                    // duplicate-play verdict). One Play, labelled.
                }
                // Pencil beside the cover: upload your own cover (or
                // pick a built-in) through the existing cover sheet,
                // which posts to playlists/{id}/cover. Not on Liked
                // Songs, and not where the server says no editing.
                if !isLiked && canEdit {
                    Button { showCover = true } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .contentShape(Circle())
                    }
                    .buttonStyle(PlainHit())
                    .controlGlass(Circle())
                    .accessibilityLabel("Change playlist cover")
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 5) {
                Text(name.isEmpty ? fallbackName : name)
                    .font(.themis(24, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                HStack(spacing: 7) {
                    // (FIX 2 update) While the list is still loading there
                    // is no count to show: "0 songs" read as an empty
                    // Liked Songs instead of a page that was still coming.
                    Text(loading && tracks.isEmpty
                         ? "Loading songs…"
                         : "\(tracks.count) songs" + (totalSeconds > 0 ? " · \(TrackRow.approxDuration(totalSeconds))" : ""))
                        .font(.themis(13))
                        .foregroundStyle(Theme.dim)
                    if collabCode != nil {
                        Label {
                            Text(owner ? "Collaborative" : "Shared with you")
                        } icon: {
                            WebIcon(name: .people, size: 11)
                        }
                            .font(.themis(11, weight: .medium))
                            .foregroundStyle(Theme.text)
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .background(Color.white.opacity(0.10), in: Capsule())
                    }
                }
            }

            HStack(spacing: 12) {
                Button {
                    guard !tracks.isEmpty else { return }
                    // Build 167: this playlist playing = Pause,
                    // tap pauses in place instead of restarting.
                    if player.contextIsActive(tracks: tracks) {
                        Haptics.light()
                        player.toggle()
                    } else {
                        player.play(tracks, startAt: 0)
                        showNowPlaying = true
                    }
                } label: {
                    HStack(spacing: 7) {
                        WebIcon(name: player.contextShowsPause(tracks: tracks) ? .pause : .play,
                                size: 16).font(.themis(14, weight: .bold))
                        Text(player.contextShowsPause(tracks: tracks) ? "Pause" : "Play")
                            .font(.themis(15, weight: .bold)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Color.white, in: Capsule())
                }
                .buttonStyle(PlainHit())
                .disabled(tracks.isEmpty)
                .opacity(tracks.isEmpty ? 0.4 : 1)

                Button {
                    guard !tracks.isEmpty else { return }
                    let shuffled = Player.artistSpaced(tracks.shuffled())
                    player.play(shuffled, startAt: 0)
                    showNowPlaying = true
                } label: {
                    HStack(spacing: 7) {
                        WebIcon(name: .shuffle, size: 16).font(.themis(14, weight: .bold))
                        Text("Shuffle").font(.themis(15, weight: .bold)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Theme.surfaceHi, in: Capsule())
                }
                .buttonStyle(PlainHit())
                .disabled(tracks.isEmpty)
                .opacity(tracks.isEmpty ? 0.4 : 1)

                Button(action: downloadAll) {
                    ZStack {
                        Circle().fill(Theme.surfaceHi)
                        if downloads.hasPending {
                            EqBars(color: .white, height: 11)
                        } else {
                            WebIcon(name: .download_outline, size: 24)
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 48, height: 48)
                }
                .buttonStyle(PlainHit())
                .disabled(tracks.isEmpty || connectivity.isOffline)
                .opacity(tracks.isEmpty || connectivity.isOffline ? 0.4 : 1)
                .accessibilityLabel("Download this playlist")

                if !isLiked {
                    Menu {
                        // Bundle 182: Share and Like-all moved here
                        // from circles in the Play/Shuffle row, which
                        // squeezed Shuffle (Claude crowding verdict).
                        // Bundle 187: Share opens share sheet (plain since
                        // bundle 188), v4 card inside.
                        Button {
                            ShareCenter.shared.sharePlaylistArt(
                                id: playlistId,
                                name: name.isEmpty ? fallbackName : name,
                                tracks: tracks, saveOnly: false,
                                coverURL: PlaylistCoverView.uploadedCoverURL(cover))
                        } label: {
                            Label { Text("Share") } icon: {
                                WebIcon(name: .image_outline, size: 16)
                            }
                        }
                        Button {
                            ShareCenter.shared.sharePlaylistArt(
                                id: playlistId,
                                name: name.isEmpty ? fallbackName : name,
                                tracks: tracks, saveOnly: true,
                                coverURL: PlaylistCoverView.uploadedCoverURL(cover))
                        } label: {
                            Label { Text("Save playlist art") } icon: {
                                WebIcon(name: .download_outline, size: 16)
                            }
                        }
                        Button {
                            ShareCenter.shared.sharePlaylist(
                                id: playlistId,
                                name: name.isEmpty ? fallbackName : name)
                        } label: {
                            Label {
                                Text("Share this playlist")
                            } icon: {
                                WebIcon(name: .share_outline, size: 16)
                            }
                        }
                        Button {
                            guard !tracks.isEmpty else { return }
                            Task { await LibraryState.shared.setLikedAll(tracks, to: !allTracksLiked) }
                        } label: {
                            Label {
                                Text(allTracksLiked ? "Remove all songs from Liked Songs" : "Add all songs to Liked Songs")
                            } icon: {
                                WebIcon(name: allTracksLiked ? .heart : .heart_outline, size: 16)
                            }
                        }
                        Button {
                            showCover = true
                        } label: {
                            Label {
                                Text("Change cover")
                            } icon: {
                                WebIcon(name: .image_outline, size: 16)
                            }
                        }
                        Button {
                            showInvite = true
                        } label: {
                            Label {
                                Text(owner ? "Invite friends" : "Share this playlist")
                            } icon: {
                                WebIcon(name: .person_add, size: 16)
                            }
                        }
                    } label: {
                        ZStack {
                            Circle().fill(Theme.surfaceHi)
                            WebIcon(name: .ellipsis_horizontal, size: 20)
                                .foregroundStyle(.white)
                        }
                        .frame(width: 48, height: 48)
                    }
                    .accessibilityLabel("Playlist options")
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .task(id: preset) {
            // Wash follows the generated cover's pair (or the preset's
            // first colour); an uploaded cover keeps the colour
            // HeroArtwork samples from the photo itself.
            if PlaylistCoverView.uploadedCoverURL(cover) != nil {
                return
            }
            if let value = preset, let builtIn = CoverPreset(rawValue: value) {
                wash = builtIn.colors.first
            } else {
                wash = CoverLook(seed: playlistId.isEmpty ? fallbackName : playlistId).pair.0
            }
        }
        .sheet(isPresented: $showCover) {
            CoverPickerView(playlistId: playlistId, currentPreset: preset) { saved in
                cover = saved.cover
                preset = saved.preset
                // The library tile must show the new cover on return,
                // not the stale summary it was opened from.
                nav.libraryVersion += 1
            }
            .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showInvite) {
            CollabInviteView(playlistId: playlistId,
                             playlistName: name.isEmpty ? fallbackName : name,
                             existingCode: collabCode) { code in
                collabCode = code
            }
            .preferredColorScheme(.dark)
        }
    }

    /// Downloads every song that is not already on disk. Copies go through the
    /// same store the row menu uses, so progress shows in both places.
    private func downloadAll() {
        // Skip songs already done or already in the queue; paused and
        // failed ones rejoin via download()'s resume/retry.
        let pending = tracks.filter { track in
            if downloads.isDownloaded(track.videoId) { return false }
            switch downloads.state(of: track.videoId) {
            case .queued, .downloading: return false
            default: return true
            }
        }
        guard !pending.isEmpty else {
            ToastCenter.shared.show("Already downloaded.")
            return
        }
        for track in pending {
            downloads.download(track)
        }
        ToastCenter.shared.show("Queued \(pending.count) song\(pending.count == 1 ? "" : "s") for download…")
    }

    private func load() async {
        loading = tracks.isEmpty
        error = nil
        if let seedTracks {
            // CI seed (see seedTracks): same ordering path as a real
            // payload, no network.
            tracks = Self.displayOrder(seedTracks.filter { $0.isPlayable },
                                       isLiked: isLiked)
            if name.isEmpty { name = fallbackName }
            loading = false
            return
        }
        do {
            let payload = try await API.shared.playlist(id: playlistId)
            tracks = Self.displayOrder(payload.items.filter { $0.isPlayable },
                                       isLiked: isLiked)
            if name.isEmpty { name = payload.name }
            cover = payload.cover
            preset = payload.preset
            collabCode = payload.collabCode
            owner = payload.owner
            canEdit = payload.canEdit
        } catch APIError.unauthorized {
            Session.shared.signOut()
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

struct PlaylistRow: View {
    let index: Int
    let track: Track
    var playing: Bool
    var showArt: Bool = false
    var onPlay: () -> Void
    @State private var downloads = DownloadStore.shared

    var body: some View {
        HStack(spacing: 6) {
            if showArt {
                // A mixed playlist shows each song's cover in the list.
                Artwork(url: track.artURL(size: 240), fallbacks: track.artFallbacks)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.leading, 18)
                    .allowsHitTesting(false)
            } else {
                // One artist: no music art in the list, just the number.
                Text("\(index)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(playing ? Theme.accent : Theme.dim)
                    .frame(width: 20, alignment: .trailing)
                    .padding(.leading, 18)
                    .allowsHitTesting(false)
            }

            Button(action: onPlay) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.themis(16, weight: .medium))
                            .foregroundStyle(playing ? Theme.accent : Theme.text)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.themis(14))
                            .foregroundStyle(Theme.dim)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if downloads.isDownloaded(track.videoId) {
                        OfflineBadge()
                    }
                    if playing {
                        EqBars(color: Theme.accent)
                    }
                }
                .padding(.vertical, 8)
                .frame(minHeight: 64)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())

            Button {
                ActionCenter.shared.present(track)
            } label: {
                WebIcon(name: .ellipsis_horizontal, size: 20)
                    .foregroundStyle(Theme.dim)
                    .frame(width: 34, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
            .accessibilityLabel("More options")
            .padding(.trailing, 12)
        }
        .trackMenu(track)
    }
}
