import SwiftUI

/// A name the action sheet can hand to a sheet presentation.
struct ArtistRef: Identifiable, Hashable {
    let name: String
    var id: String { name }
}

/// The artist page the web player opens from a search result or a row's
/// byline. The server has no separate artist endpoint, but its search already
/// returns the artist's catalogue plus the matching seed, which is exactly what
/// this screen draws.
struct ArtistView: View {
    let name: String

    @Environment(\.dismiss) private var dismiss
    @State private var player = Player.shared
    @State private var tracks: [Track] = []
    @State private var loading = true
    @State private var error: String?
    @State private var showNowPlaying = false
    @State private var making = false
    @State private var notice: String?
    @State private var releases: [Release] = []
    @State private var heroImage: URL?
    @State private var openRelease: Release?

    private var artURL: URL? { heroImage ?? tracks.first?.artURL(size: 1280) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                header
                if loading {
                    SkeletonTracks(count: 8)
                        .padding(.top, 14)
                } else if let error {
                    ErrorNote(message: error) { Task { await load() } }
                        .padding(.top, 16)
                } else if tracks.isEmpty {
                    Text("No songs for this artist yet.")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.dim)
                        .padding(.horizontal, 18)
                        .padding(.top, 24)
                } else {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { offset, track in
                        ArtistRow(track: track, index: offset + 1,
                                  playing: player.current?.id == track.id) {
                            player.play(tracks, startAt: offset)
                            showNowPlaying = true
                        }
                        .contextMenu { TrackMenu(track: track) }
                    }
                    // Two shelves, the way the web (and Spotify / Apple Music)
                    // split a discography.
                    ReleaseShelf(title: "Albums", releases: releases.filter(\.isAlbum), open: { openRelease = $0 })
                    ReleaseShelf(title: "Singles & EPs", releases: releases.filter { !$0.isAlbum }, open: { openRelease = $0 })
                }
            }
            .padding(.bottom, 90)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .fullScreenCover(isPresented: $showNowPlaying) { NowPlayingView() }
        .navigationDestination(item: $openRelease) { rel in
            ReleaseView(release: rel, artistTracks: tracks)
        }
        .task { if tracks.isEmpty { await load() } }
        .task { await loadDiscography() }
    }

    private func loadDiscography() async {
        guard releases.isEmpty, let detail = try? await API.shared.artist(name) else { return }
        releases = detail.releases
        heroImage = detail.image
    }

    private var header: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(Theme.surfaceHi)
                if let artURL {
                    Artwork(url: artURL)
                } else {
                    Text(String(name.prefix(1)).uppercased())
                        .font(.system(size: 46, weight: .bold))
                        .foregroundStyle(Theme.dim)
                }
            }
            .frame(width: 152, height: 152)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 1))
            .padding(.top, 12)

            VStack(spacing: 4) {
                Text(name)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center)
                Text("Artist" + (tracks.isEmpty ? "" : " · \(tracks.count) songs"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.dim)
            }

            HStack(spacing: 12) {
                Button {
                    guard !tracks.isEmpty else { return }
                    player.play(tracks, startAt: 0)
                    showNowPlaying = true
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "play.fill").font(.system(size: 13, weight: .bold))
                        Text("Play").font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(tracks.isEmpty)
                .opacity(tracks.isEmpty ? 0.4 : 1)

                Button {
                    guard !tracks.isEmpty else { return }
                    player.play(tracks.shuffled(), startAt: 0)
                    showNowPlaying = true
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "shuffle").font(.system(size: 13, weight: .bold))
                        Text("Shuffle").font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Theme.surfaceHi, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(tracks.isEmpty)
                .opacity(tracks.isEmpty ? 0.4 : 1)

                Button {
                    Task { await makePlaylist() }
                } label: {
                    ZStack {
                        Circle().fill(Theme.surfaceHi)
                        if making {
                            EqBars(color: .white, height: 11)
                        } else {
                            Image(systemName: "text.badge.plus")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .disabled(making || tracks.isEmpty)
                .opacity(tracks.isEmpty ? 0.4 : 1)
                .accessibilityLabel("Make a playlist from this artist")
            }
            .padding(.horizontal, 18)

            if let notice {
                InAppNotice(text: notice, good: !notice.lowercased().contains("could not"))
                    .padding(.horizontal, 18)
                    .padding(.bottom, 6)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// The server searches the artist's catalogue and writes a real playlist,
    /// so the result survives a restart and is in the Library tab immediately.
    private func makePlaylist() async {
        guard !making else { return }
        making = true
        notice = nil
        defer { making = false }
        do {
            let playlist = try await API.shared.playlistFromArtist(name)
            notice = "\(playlist.name) added to your library — \(playlist.count) songs."
        } catch {
            notice = error.localizedDescription
        }
    }

    private func load() async {
        loading = tracks.isEmpty
        error = nil
        do {
            let payload = try await API.shared.search(name, similar: false)
            var seen = Set<String>()
            var merged: [Track] = []
            for track in payload.artistTracks + payload.results {
                guard track.isPlayable else { continue }
                let key = "\(track.title.lowercased())|\(track.artist.lowercased())"
                if seen.contains(key) { continue }
                seen.insert(key)
                merged.append(track)
            }
            // Keep this artist's own recordings. The search also returns
            // covers, features and same-word songs, and a profile made of
            // those is not a profile; if there are too few, show the list as
            // the server ranked it rather than an empty page.
            let target = name.lowercased()
            let own = merged.filter { $0.artist.lowercased().contains(target) }
            tracks = Array((own.count >= 3 ? own : merged).prefix(60))
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

private struct ArtistRow: View {
    let track: Track
    let index: Int
    var playing: Bool
    var onPlay: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text("\(index)")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(playing ? Theme.accent : Theme.dim)
                .frame(width: 20, alignment: .trailing)

            Button(action: onPlay) {
                HStack(spacing: 12) {
                    Artwork(url: track.artURL(size: 240))
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(playing ? Theme.accent : Theme.text)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.dim)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if playing {
                        EqBars(color: Theme.accent)
                    } else if let ms = track.durationMs, ms > 0 {
                        Text(TrackRow.clock(Double(ms) / 1000))
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(Theme.dim)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                ActionCenter.shared.present(track)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.dim)
                    .frame(width: 30, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More options")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
    }
}


/// A horizontal shelf of albums or singles under an artist's songs.
private struct ReleaseShelf: View {
    let title: String
    let releases: [Release]
    var open: (Release) -> Void

    var body: some View {
        if !releases.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.system(size: 18.4, weight: .bold))
                    .tracking(-0.7)
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 13) {
                        ForEach(releases) { rel in
                            Button { open(rel) } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    Artwork(url: rel.cover)
                                        .frame(width: 148, height: 148)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    Text(rel.name)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Theme.text)
                                        .lineLimit(1)
                                    Text(rel.subtitle)
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.dim)
                                        .lineLimit(1)
                                }
                                .frame(width: 148, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressScale(scale: 0.96))
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.top, 26)
        }
    }
}

/// One album / single / EP: cover, Play + Shuffle, and its songs. Falls back
/// to the artist's songs from that album when the server sent no item list,
/// like the web's `rel.items || catalog`.
struct ReleaseView: View {
    let release: Release
    let artistTracks: [Track]

    @State private var player = Player.shared
    @State private var showNowPlaying = false

    private var songs: [Track] {
        let own = release.items.filter(\.isPlayable)
        if !own.isEmpty { return own }
        return artistTracks.filter { ($0.album ?? "").lowercased() == release.name.lowercased() }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 14) {
                    Artwork(url: release.cover)
                        .frame(width: 220, height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .padding(.top, 12)
                    VStack(spacing: 4) {
                        Text(release.name)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(Theme.text)
                            .multilineTextAlignment(.center)
                        Text(release.subtitle)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.dim)
                    }
                    HStack(spacing: 12) {
                        Button {
                            guard !songs.isEmpty else { return }
                            player.play(songs, startAt: 0); showNowPlaying = true
                        } label: {
                            Text("Play").font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity).frame(height: 44)
                                .background(Color.white, in: Capsule())
                        }
                        Button {
                            guard !songs.isEmpty else { return }
                            player.play(songs.shuffled(), startAt: 0); showNowPlaying = true
                        } label: {
                            Text("Shuffle").font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity).frame(height: 44)
                                .background(Theme.surfaceHi, in: Capsule())
                        }
                    }
                    .buttonStyle(PressScale(scale: 0.96))
                    .disabled(songs.isEmpty)
                    .opacity(songs.isEmpty ? 0.4 : 1)
                    .padding(.horizontal, 18)
                }
                .frame(maxWidth: .infinity)

                if songs.isEmpty {
                    Text("No songs listed for this release.")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.dim)
                        .padding(.horizontal, 18).padding(.top, 24)
                } else {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { offset, track in
                        TrackRow(track: track, playing: player.current?.id == track.id) {
                            player.play(songs, startAt: offset); showNowPlaying = true
                        }
                        .padding(.horizontal, 16)
                    }
                    .padding(.top, 18)
                }
            }
            .padding(.bottom, 90)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .navigationTitle(release.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .fullScreenCover(isPresented: $showNowPlaying) { NowPlayingView() }
    }
}
