import SwiftUI

struct OtherProfileView: View {
    let handle: String
    @State private var profile: SocialProfile?
    @State private var activity: [FriendActivity] = []
    @State private var state = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let p = profile {
                    if let np = p.nowPlaying {
                        NowPlayingBubble(title: np.title, artist: np.artist)
                            .transition(.opacity)
                    }
                    HStack(spacing: 14) {
                        ZStack {
                            Circle().fill(Theme.surfaceHi).frame(width: 64, height: 64)
                            if !p.picture.isEmpty, let url = API.mediaURL(p.picture) {
                                Artwork(url: url).frame(width: 64, height: 64).clipShape(Circle())
                            } else {
                                Text(String(p.displayName.prefix(1)).uppercased())
                                    .font(.system(size: 26, weight: .bold)).foregroundStyle(Theme.text)
                            }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.displayName).font(.system(size: 27, weight: .semibold)).foregroundStyle(Theme.text)
                            Text("@\(p.handle)").foregroundStyle(Theme.dim)
                            if p.followsYou { Text("Follows you").font(.system(size: 12)).foregroundStyle(Theme.dim) }
                        }
                        Spacer()
                        Menu {
                            Button(role: .destructive) {
                                Task { _ = try? await API.shared.block(user: p.handle, unblock: false); state = "Blocked" }
                            } label: { Text("Block @\(p.handle)") }
                        } label: { WebIcon(name: .ellipsis_horizontal, size: 22).foregroundStyle(Theme.text) }
                    }
                    HStack(spacing: 24) {
                        VStack(alignment: .leading) { Text("\(p.followersCount)").bold().foregroundStyle(Theme.text); Text("Followers").foregroundStyle(Theme.dim) }
                        VStack(alignment: .leading) { Text("\(p.followingCount)").bold().foregroundStyle(Theme.text); Text("Following").foregroundStyle(Theme.dim) }
                    }
                    HStack(spacing: 12) {
                        Button(state.isEmpty ? (p.isFollowing ? "Following" : "Follow") : state) {
                            Task {
                                state = (try? await API.shared.follow(p.handle, unfollow: p.isFollowing)) ?? state
                                profile = try? await API.shared.socialUser(p.handle)
                            }
                        }
                        .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                        NavigationLink { ChatView() } label: { Text("Message") }
                            .buttonStyle(.bordered)
                    }
                    if !p.artists.isEmpty {
                        Text("TOP ARTISTS").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim)
                        Text(p.artists.joined(separator: " · ")).foregroundStyle(Theme.text)
                    }
                    let byHandle = activity.filter { $0.handle == p.handle }
                    let theirs = byHandle.isEmpty ? activity.filter { $0.listener == p.displayName } : byHandle
                    if !theirs.isEmpty {
                        Text("FRIEND ACTIVITY").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim)
                        ForEach(theirs, id: \.ts) { a in
                            if let track = a.track {
                                Button { Player.shared.playSingle(track) } label: {
                                    Text("\(a.title) — \(a.artist)").foregroundStyle(Theme.text)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                }.buttonStyle(PlainHit())
                            } else {
                                Text("\(a.title) — \(a.artist)").foregroundStyle(Theme.text)
                            }
                        }
                    }
                } else {
                    WavyLoader()
                }
            }.padding(16)
        }
        .screenBackground()
        .navigationTitle("@\(handle)")
        .task {
            profile = try? await API.shared.socialUser(handle)
            activity = (try? await API.shared.friendActivity()) ?? []
            // Keep the bubble live: song changes and stops show up
            // without leaving the profile.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(12))
                if Task.isCancelled { break }
                if let fresh = try? await API.shared.socialUser(handle) {
                    profile = fresh
                }
            }
        }
    }
}
