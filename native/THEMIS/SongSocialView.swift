import SwiftUI

struct SongSocial: Codable {
    struct Friend: Codable, Identifiable {
        let listener: String
        let plays: Int
        let ts: String?
        var id: String { listener }
    }
    let friendsPlayed: [Friend]
    let friendPlays: Int
    enum CodingKeys: String, CodingKey {
        case friendsPlayed = "friends_played"
        case friendPlays = "friend_plays"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        friendsPlayed = (try c.decodeIfPresent([Friend].self, forKey: .friendsPlayed)) ?? []
        friendPlays = (try c.decodeIfPresent(Int.self, forKey: .friendPlays)) ?? 0
    }
}

/// Song page: the song as a social object. Friends who played it
/// (people you follow, privacy-respecting, no emails), recent friend
/// activity, and sounds-like. Reached from every track menu.
struct SongPageView: View {
    let track: Track
    @Environment(\.dismiss) private var dismiss
    @State private var player = Player.shared
    @State private var library = LibraryState.shared
    @State private var social: SongSocial?
    @State private var activity: [FriendActivity] = []
    @State private var similar: [Track] = []
    @State private var loading = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Artwork(url: track.artURL(size: 900), fallbacks: track.artFallbacks)
                        .aspectRatio(1, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.displayTitle).font(.system(size: 28, weight: .bold)).foregroundStyle(Theme.text)
                        Button { ActionCenter.shared.openArtist(track.displayArtist) } label: {
                            Text(track.displayArtist).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.dim)
                        }.buttonStyle(PlainHit())
                    }
                    HStack(spacing: 12) {
                        Button { player.playSingle(track) } label: {
                            Label("Play", systemImage: "play.fill")
                                .font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.bg)
                                .padding(.horizontal, 22).frame(height: 44).background(Theme.accent, in: Capsule())
                        }.buttonStyle(PlainHit())
                        Button { Task { await library.toggleLike(track) } } label: {
                            Image(systemName: library.isLiked(track) ? "heart.fill" : "heart")
                                .font(.system(size: 20)).foregroundStyle(Theme.text)
                                .frame(width: 44, height: 44).background(Theme.surface, in: Circle())
                        }.buttonStyle(PlainHit())
                    }
                    section("Friends who played this")
                    if loading {
                        HStack(spacing: 10) { WavyLoader(); Text("Loading…").foregroundStyle(Theme.dim) }
                    } else if let social, !social.friendsPlayed.isEmpty {
                        ForEach(social.friendsPlayed) { friend in
                            HStack {
                                Text(friend.listener).foregroundStyle(Theme.text)
                                Spacer()
                                Text(friend.plays > 1 ? "played \(friend.plays)×" : "played")
                                    .font(.system(size: 12)).foregroundStyle(Theme.dim)
                            }
                        }
                    } else {
                        Text("No one you follow has played this yet. Send it to a friend.")
                            .font(.system(size: 13)).foregroundStyle(Theme.dim)
                    }
                    if !activity.isEmpty {
                        section("Friend activity")
                        ForEach(Array(activity.prefix(8).enumerated()), id: \.offset) { _, item in
                            if let track = item.track {
                                Button { player.playSingle(track) } label: {
                                    activityRow(item)
                                }.buttonStyle(PlainHit())
                            } else {
                                activityRow(item)
                            }
                        }
                    }
                    if !similar.isEmpty {
                        section("Sounds like")
                        ForEach(similar.prefix(8)) { t in
                            TrackRow(track: t) { player.play(similar, startAt: similar.firstIndex(of: t) ?? 0) }
                        }
                    }
                }
                .padding(20)
            }
            .screenBackground()
            .navigationTitle("Song")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .task { await load() }
    }

    private func activityRow(_ item: FriendActivity) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("\(item.listener) played \(item.title)")
                .font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
            Text(item.artist).font(.system(size: 12)).foregroundStyle(Theme.dim).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func section(_ title: String) -> some View {
        Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(1.1).foregroundStyle(Theme.dim)
    }

    private func load() async {
        if let vid = track.videoId {
            social = try? await API.shared.songSocial(videoId: vid)
            similar = (try? await API.shared.similar(trackId: vid)) ?? []
        }
        activity = (try? await API.shared.friendActivity()) ?? []
        loading = false
    }
}

/// Blend-lite: shared songs first, then each side's picks from artists
/// you both keep. Creates a playlist both people can see.
struct BlendButton: View {
    let code: String
    let with: String
    @State private var busy = false
    @State private var done: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                guard !busy else { return }
                busy = true
                Task {
                    defer { busy = false }
                    if let pl = try? await API.shared.makeBlend(code: code) {
                        done = "Blend made: \(pl.name) · \(pl.count) songs. It's in both your libraries."
                        ToastCenter.shared.show("Blend made")
                    } else {
                        done = "Couldn't make the Blend — try again."
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if busy { WavyLoader() }
                    BlendMark(size: 20, left: Theme.bg, right: Theme.dim)
                    Text("Make our Blend")
                        .font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.bg)
                }
                .frame(maxWidth: .infinity).frame(height: 48)
                .background(Theme.accent, in: Capsule())
            }.buttonStyle(PlainHit()).disabled(busy)
            Text(done ?? "Shared songs plus picks from artists you both keep, in one playlist you both see.")
                .font(.system(size: 12)).foregroundStyle(Theme.dim)
        }
    }
}
