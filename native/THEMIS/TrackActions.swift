import SwiftUI
import UIKit

/// Liked Songs and the user's playlists, shared by every row instead of being
/// fetched once per screen. The heart has to look right on Home, in Search, in
/// a playlist and on the full player at the same moment.
@MainActor
@Observable
final class LibraryState {
    static let shared = LibraryState()

    private(set) var liked: Set<String> = []
    /// Normalised title+artist keys of the liked songs. Likes are per
    /// SONG, not per upload: the catalogue holds the same song on
    /// several rows (different uploads), and a row the user never
    /// tapped must still show liked when another row of that song is.
    private(set) var likedSongs: Set<String> = []
    private(set) var playlists: [PlaylistSummary] = []
    private var loadedLikes = false

    /// One song identity: title + artist, lowercased, letters and
    /// numbers only. Same rule the queue uses to dedupe a song, so a
    /// liked song and its duplicate rows share one key.
    static func songKey(title: String, artist: String) -> String {
        let raw = "\(title) \(artist)".lowercased()
        return raw.filter { $0.isLetter || $0.isNumber }
    }

    func isLiked(_ track: Track) -> Bool {
        if let videoId = track.videoId, liked.contains(videoId) { return true }
        return likedSongs.contains(Self.songKey(title: track.title, artist: track.artist))
    }

    func refresh() async {
        // Liked ids and the library do not depend on each other: run them
        // together, like the web loads its library in parallel.
        async let likedTracks = API.shared.likedTracks()
        async let payload = API.shared.library()
        if let tracks = try? await likedTracks {
            liked = Set(tracks.compactMap { $0.videoId })
            likedSongs = Set(tracks.map { Self.songKey(title: $0.title, artist: $0.artist) })
            loadedLikes = true
        }
        if let payload = try? await payload {
            playlists = payload.playlists
        }
    }

    func refreshPlaylists() async {
        if let payload = try? await API.shared.library() {
            playlists = payload.playlists
        }
    }

    /// True when every song in the list is already in Liked Songs.
    func allLiked(_ tracks: [Track]) -> Bool {
        !tracks.isEmpty && tracks.allSatisfy { isLiked($0) }
    }

    /// Like (or unlike) a whole album / playlist at once. Optimistic,
    /// then reconciled on the next library refresh, like the single toggle.
    func setLikedAll(_ tracks: [Track], to liked: Bool) async {
        let ids = tracks.compactMap(\.videoId)
        guard !ids.isEmpty else { return }
        let keys = tracks.map { Self.songKey(title: $0.title, artist: $0.artist) }
        if liked {
            ids.forEach { self.liked.insert($0) }
            keys.forEach { self.likedSongs.insert($0) }
        } else {
            ids.forEach { self.liked.remove($0) }
            keys.forEach { self.likedSongs.remove($0) }
        }
        ToastCenter.shared.show(liked ? "Added \(ids.count) songs to Liked Songs" : "Removed \(ids.count) songs from Liked Songs")
        do {
            try await API.shared.setLiked(tracks, liked: liked)
        } catch {
            // Same rule as the single toggle: do not revert the optimistic
            // flip on a failed POST; the next refresh reconciles it.
        }
    }

    /// Optimistic, then reconciled with what the server stored.
    /// (dt/150) SET, not toggle: POST /likes toggles server-side, so a
    /// retry flipped the heart back and the app never reverted honestly.
    /// /likes/batch takes like: bool, so a retry is idempotent. On a
    /// failed POST (after one retry) the heart reverts to the true state
    /// and says so — a wrong heart is worse than a slow one.
    func toggleLike(_ track: Track) async {
        defer { Player.shared.syncLikeCommand() }
        guard let videoId = track.videoId else { return }
        let wasLiked = isLiked(track)
        let wantLiked = !wasLiked
        let key = Self.songKey(title: track.title, artist: track.artist)
        if wasLiked {
            liked.remove(videoId)
            likedSongs.remove(key)
        } else {
            liked.insert(videoId)
            likedSongs.insert(key)
        }
        // The heart filling is not feedback on its own: say so, like
        // every other action does ("Added to queue", "Link copied").
        ToastCenter.shared.show(wasLiked ? "Removed from Liked Songs" : "Added to Liked Songs")
        // The Home Screen Like action becomes Remove, and vice versa.
        Task { @MainActor in ShortcutCenter.update() }
        var saved = false
        do {
            try await API.shared.setLiked([track], liked: wantLiked)
            saved = true
        } catch {
            // One retry: a slow server often fails the first POST.
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            do {
                try await API.shared.setLiked([track], liked: wantLiked)
                saved = true
            } catch {
                // Honest revert: the server never stored it, so the
                // heart goes back to the true state instead of lying.
                if wasLiked {
                    liked.insert(videoId)
                    likedSongs.insert(key)
                } else {
                    liked.remove(videoId)
                    likedSongs.remove(key)
                }
                ToastCenter.shared.show("Couldn't save that like — try again")
            }
        }
        // Liking the track playing now is a strong taste signal:
        // top the queue tail up seeded from it (append-only,
        // through the gate). Only on a saved like, never unlike.
        if saved, wantLiked,
           Player.shared.current?.id == track.id
            || Player.shared.current?.videoId == videoId {
            Player.shared.topUpFromCurrent(reason: "like")
        }
    }
}

/// One place that decides which track the action sheet is about, so a row in
/// any tab can open the same sheet the web player opens on long-press.
@MainActor
@Observable
final class ActionCenter {
    static let shared = ActionCenter()
    var track: Track?
    var artist: String?

    func present(_ track: Track) {
        self.track = track
    }

    func openArtist(_ name: String) {
        hideKeyboard()
        let trimmed = name.split(separator: ",").first.map(String.init) ?? name
        artist = trimmed.trimmingCharacters(in: .whitespacesAndNewlines).themisArtist
    }
}

// MARK: - Sheet

struct TrackActionSheet: View {
    let track: Track

    @State private var library = LibraryState.shared
    @State private var downloads = DownloadStore.shared
    @State private var connectivity = Connectivity.shared
    @State private var player = Player.shared
    @State private var lyricsSettings = LyricsSettings.shared
    @State private var lyricsAvail = LyricsAvailability.shared
    @StateObject private var share = ShareCenter.shared
    @State private var showPlaylists = false
    @State private var showLanguages = false
    @State private var showSongPage = false
    @State private var notice: String?
    @State private var showSendRec = false

    private var liked: Bool { library.isLiked(track) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule()
                .fill(Theme.hairline)
                .frame(width: 36, height: 4)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)

            HStack(spacing: 12) {
                Artwork(url: track.artURL(size: 240), fallbacks: track.artFallbacks, placeholderInitial: track.displayTitle)
                    .frame(width: 46, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(ShareCenter.cleanShareTitle(track.title))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                }
                .frame(minWidth: 0, maxWidth: .infinity)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            // Bundle204: header sits IN the frosted panel -- a
            // translucent lift only, no second solid/glass slab.
            .background(Color.white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1))
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 8)

            ScrollView {
                VStack(spacing: 0) {
                    // Bundle 187: one Share row. It opens the share
                    // sheet (plain since bundle 188 -- the glass
                    // header row above is this menu's only glass)
                    // -- card preview, song/lyrics swipe, targets
                    // below. Full-bleed poster card.
                    row(.share_outline, "Share", nil) {
                        share.shareArtwork(track: track)
                    }
                    row(.link, "Copy link", "playthemis.xyz/s/track") {
                        if let link = ShareLinks.track(track) {
                            UIPasteboard.general.string = link.absoluteString
                            ToastCenter.shared.show("Link copied.")
                        }
                        ActionCenter.shared.track = nil
                    }
                    row(.add, "Add to queue", nil) {
                        player.addToQueue(track)
                        ActionCenter.shared.track = nil
                    }
                    row(.play_forward, "Play next", nil) {
                        player.playNext(track)
                        ActionCenter.shared.track = nil
                    }
                    row(liked ? .heart : .heart_outline, liked ? "Remove from Liked Songs" : "Like", nil) {
                        Task { await library.toggleLike(track) }
                    }
                    row(.add_circle_outline, "Add to playlist", nil) {
                        // Build 103: a real popup sheet (like playback
                        // speed), not an inline list unfolding inside
                        // this menu and pushing every row down.
                        showPlaylists = true
                    }
                    .accessibilityIdentifier("add-to-playlist")
                    if downloads.isDownloaded(track.videoId) || downloads.localURL(for: track) != nil {
                        row(.trash, "Remove download", downloads.sizeText(downloads.item(for: track)?.bytes ?? 0)) {
                            downloads.remove(track.videoId ?? "")
                            notice = "Download removed."
                            ToastCenter.shared.show("Download removed.")
                        }
                    } else {
                    row(.download_outline, downloads.menuLabel(for: track),
                            connectivity.isOffline ? "needs internet" : nil,
                            disabled: connectivity.isOffline) {
                            // This sheet is a custom overlay, not a system
                            // sheet, so @Environment dismiss does nothing
                            // and the sheet stayed up hiding the toast.
                            // Close it by clearing the track, then toast.
                            ActionCenter.shared.track = nil
                            downloads.download(track)
                            notice = "Downloading."
                            ToastCenter.shared.show("Downloading…")
                        }
                    }
                    // Bundle198 hide song (local + reversible,
                    // distinct from the taste signal below).
                    if HiddenSongs.isHidden(track) {
                        row(.checkmark_circle, "Unhide this song", "Show it again everywhere") {
                            player.setHidden(track, false)
                            ToastCenter.shared.show("Song unhidden")
                            ActionCenter.shared.track = nil
                        }
                    } else {
                        row(.close_circle_outline, "Hide this song", "Stops showing in queues and lists") {
                            player.setHidden(track, true)
                            ToastCenter.shared.show("Song hidden")
                            ActionCenter.shared.track = nil
                        }
                    }
                    row(.close_circle_outline, "Don't recommend this song", nil) {
                        player.dontRecommend(track)
                        ToastCenter.shared.show("Won't recommend this song")
                        ActionCenter.shared.track = nil
                    }
                    // iOS Song page is a real screen, not the disabled Android row.
                    row(.musical_notes, "Song page", nil) {
                        showSongPage = true
                    }
                    row(.person, "Go to artist", nil) {
                        ActionCenter.shared.openArtist(track.artist)
                        ActionCenter.shared.track = nil
                    }
                    row(.sparkles_outline, "Co-sign", nil) {
                        Task {
                            do { try await API.shared.cosign(track); ToastCenter.shared.show("Co-signed") }
                            catch { ToastCenter.shared.show(error.localizedDescription) }
                        }
                        ActionCenter.shared.track = nil
                    }
                    row(.chatbubble_outline, "Send to a friend", nil) { showSendRec = true }
                    // Lyrics rows: only when the track is known to have
                    // lyrics. While the check is still running they show
                    // disabled; when the track has none they are hidden
                    // entirely -- the menu knows, so the user never taps
                    // one of them on a track that has no lyrics.
                    if lyricsAvail.state(for: track) != .noLyrics {
                        let lstate = lyricsAvail.state(for: track)
                        row(.sparkles_outline, "Meanings",
                            lstate != .hasLyrics ? "Checking for lyrics…" : (lyricsSettings.meaningsOn ? "AI-generated · On" : "AI-generated line meanings"),
                            checked: lyricsSettings.meaningsOn,
                            disabled: lstate != .hasLyrics) {
                            lyricsSettings.meaningsOn.toggle()
                        }
                    }

                    if let notice = notice ?? share.notice {
                        Text(notice)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.dim)
                            .padding(.top, 12)
                    }

                    Button("Close") { ActionCenter.shared.track = nil }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                        .padding(.horizontal, 20)
                        .padding(.top, 14)
                        .padding(.bottom, 20)
                }
            }
        }
        // (1.17dn) Finite width cap, the same guarantee that fixed
        // the main player in 1.17dk and the queue sheet: a long
        // track title (lineLimit(1) in the header) reports its full
        // unwrapped ideal width and inflated this menu past the
        // screen, clipping the title. The cap clamps the menu to
        // the screen; the header truncates inside it.
        .frame(maxWidth: UIScreen.main.bounds.width - 16)
        // Bundle204: NO solid background here -- this Theme.bg
        // fill is what killed the frosted transparency. The
        // panel's menuGlass at the call site is the ground.
        // Bundle195: same glass material as ... menu.
        .presentationBackground { Color.clear.menuGlass(Rectangle()) }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.hidden)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showPlaylists) {
            PlaylistPickerSheet(track: track) {
                // Added: close the action menu under the sheet too.
                ActionCenter.shared.track = nil
            }
        }
        .sheet(isPresented: $showSendRec) { SendRecSheet(track: track) }
        .sheet(isPresented: $showSongPage) { SongPageView(track: track) }
        .onAppear {
            Task { await library.refresh() }
            Task { await lyricsAvail.check(track: track) }
        }
    }

    /// The Translate target language, as chips. Tapping one sets it
    /// (remembered in UserDefaults by LyricsSettings) and the lyrics
    /// panel reloads in that language.
    private var languagePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(TranslateLanguage.allCases) { lang in
                    Button {
                        lyricsSettings.translateLanguage = lang.rawValue
                    } label: {
                        Text(lang.rawValue)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(lyricsSettings.translateLanguage == lang.rawValue ? Theme.bg : Theme.text)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(
                                lyricsSettings.translateLanguage == lang.rawValue
                                    ? Theme.accent
                                    : Theme.surface,
                                in: Capsule())
                    }
                    .buttonStyle(PlainHit())
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
        }
    }

    private func row(_ icon: WebIconName, _ title: String, _ subtitle: String?, checked: Bool = false, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                WebIcon(name: icon, size: 18)
                    .foregroundStyle(disabled ? Theme.dim : Theme.text)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(disabled ? Theme.dim : Theme.text)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.dim)
                    }
                }
                Spacer(minLength: 8)
                if checked {
                    WebIcon(name: .checkmark, size: 18)
                        .foregroundStyle(Theme.text)
                }
            }
            .padding(.horizontal, 20)
            .frame(height: 55)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainHit())
        .disabled(disabled)
        .opacity(disabled ? 0.55 : 1)
    }

}

/// Add to playlist, as a popup in the playback-speed sheet's shape
/// (build 103): NavigationStack + List, inline title, Done in the
/// toolbar, full-width 44pt+ rows, glass sheet presentation.
/// Create new playlist is the prominent first row -- a big white
/// capsule, not a text field buried under the list. Tapping a
/// playlist adds the song, toasts, and dismisses both sheets.
struct PlaylistPickerSheet: View {
    let track: Track
    var onAdded: () -> Void = {}

    @State private var library = LibraryState.shared
    @State private var showCreate = false
    @State private var playlistName = ""
    @State private var creating = false
    @State private var addingId: String?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if showCreate {
                        VStack(spacing: 12) {
                            TextField("Playlist name", text: $playlistName)
                                .font(.system(size: 17))
                                .foregroundStyle(Theme.text)
                                .focused($nameFocused)
                                .submitLabel(.done)
                                .onSubmit { createAndAdd() }
                                .padding(.horizontal, 14)
                                .frame(height: 50)
                                .background(Theme.surface,
                                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .accessibilityIdentifier("new-playlist-name")
                            Button { createAndAdd() } label: {
                                HStack(spacing: 8) {
                                    if creating {
                                        EqBars(color: .black, height: 10)
                                    } else {
                                        WebIcon(name: .add, size: 18)
                                    }
                                    Text("Create playlist")
                                        .font(.system(size: 16, weight: .semibold))
                                }
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .frame(height: 52)
                                .background(Color.white, in: Capsule())
                                .contentShape(Capsule())
                            }
                            .buttonStyle(PlainHit())
                            .disabled(playlistName.trimmingCharacters(in: .whitespaces).isEmpty || creating)
                            .opacity(playlistName.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)
                            .accessibilityIdentifier("create-playlist-confirm")
                        }
                        .padding(.vertical, 6)
                        .listRowBackground(Color.clear)
                    } else {
                        Button {
                            withAnimation(.easeOut(duration: 0.2)) { showCreate = true }
                            nameFocused = true
                        } label: {
                            HStack(spacing: 10) {
                                WebIcon(name: .add, size: 20)
                                Text("Create new playlist")
                                    .font(.system(size: 17, weight: .semibold))
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(.black)
                            .padding(.horizontal, 18)
                            .frame(maxWidth: .infinity)
                            .frame(height: 56)
                            .background(Color.white, in: Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(PlainHit())
                        .accessibilityIdentifier("create-playlist-row")
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    }
                    if let error {
                        Text(error)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.dim)
                            .listRowBackground(Color.clear)
                    }
                }
                Section {
                    if library.playlists.isEmpty {
                        Text("No playlists yet — create your first one above.")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.dim)
                            .frame(minHeight: 44)
                    }
                    ForEach(library.playlists) { playlist in
                        Button { add(to: playlist) } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Theme.surfaceHi)
                                        .frame(width: 44, height: 44)
                                    if let cover = playlist.cover, !cover.isEmpty,
                                       let url = API.mediaURL(cover) {
                                        Artwork(url: url)
                                            .frame(width: 44, height: 44)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    } else {
                                        WebIcon(name: .musical_notes, size: 20)
                                            .foregroundStyle(Theme.dim)
                                    }
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name)
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundStyle(Theme.text)
                                        .lineLimit(1)
                                    Text(playlist.count == 1 ? "1 song" : "\(playlist.count) songs")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(Theme.dim)
                                }
                                Spacer(minLength: 8)
                                if addingId == playlist.id {
                                    EqBars(color: Theme.text, height: 10)
                                }
                            }
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainHit())
                        .disabled(addingId != nil)
                        .accessibilityIdentifier("playlist-picker-row")
                        .accessibilityLabel("Add to \(playlist.name)")
                    }
                } header: {
                    Text("Your playlists")
                }
            }
            .navigationTitle("Add to playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("playlist-picker-done")
                }
            }
            .task { await library.refreshPlaylists() }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("playlist-picker-sheet")
        .sheetMiniPlayer()
    }

    private func add(to playlist: PlaylistSummary) {
        guard addingId == nil else { return }
        addingId = playlist.id
        error = nil
        Task {
            defer { addingId = nil }
            do {
                try await API.shared.addToPlaylist(id: playlist.id, track: track)
                ToastCenter.shared.show("Added to \(playlist.name).")
                dismiss()
                onAdded()
            } catch {
                self.error = "Could not add to \(playlist.name) — try again."
            }
        }
    }

    private func createAndAdd() {
        let name = playlistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !creating else { return }
        creating = true
        error = nil
        Task {
            defer { creating = false }
            do {
                let playlist = try await API.shared.createPlaylist(name: name)
                try await API.shared.addToPlaylist(id: playlist.id, track: track)
                await library.refreshPlaylists()
                ToastCenter.shared.show("Added to \(playlist.name).")
                dismiss()
                onAdded()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The long-press menu every track row gets. It carries the same actions as
/// the sheet so nothing needs a trip to the full player.
struct TrackMenu: View {
    let track: Track
    @State private var library = LibraryState.shared
    @State private var downloads = DownloadStore.shared
    @State private var connectivity = Connectivity.shared

    var body: some View {
        Button {
            Player.shared.playNext(track)
        } label: { Label { Text("Play next") } icon: { WebIcon(name: .play_forward, size: 16) } }

        Button {
            Player.shared.addToQueue(track)
        } label: { Label { Text("Add to queue") } icon: { WebIcon(name: .add, size: 16) } }

        Button {
            Task { await library.toggleLike(track) }
        } label: {
            Label {
                Text(library.isLiked(track) ? "Remove from Liked Songs" : "Like")
            } icon: {
                WebIcon(name: library.isLiked(track) ? .heart : .heart_outline, size: 16)
            }
        }

        Button {
            ActionCenter.shared.present(track)
        } label: { Label { Text("Add to playlist") } icon: { WebIcon(name: .add_circle_outline, size: 16) } }

        if downloads.isDownloaded(track.videoId) {
            Button {
                downloads.remove(track.videoId ?? "")
            } label: { Label { Text("Remove download") } icon: { WebIcon(name: .trash, size: 16) } }
        } else {
            Button {
                downloads.download(track)
                ToastCenter.shared.show("Downloading…")
            } label: { Label { Text(downloads.menuLabel(for: track)) } icon: { WebIcon(name: .download_outline, size: 16) } }
                .disabled(connectivity.isOffline)
        }

        Button {
            ActionCenter.shared.openArtist(track.artist)
        } label: { Label { Text("Go to artist") } icon: { WebIcon(name: .person, size: 16) } }
    }
}
