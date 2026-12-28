import SwiftUI

struct OtherProfileView: View {
    let handle: String
    @State private var profile: SocialProfile?
    @State private var activity: [FriendActivity] = []
    @State private var state = ""
    @State private var loadError: String?
    @State private var showReport = false
    @State private var confirmBlock = false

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
                            Button { showReport = true } label: {
                                Text("Report @\(p.handle)")
                            }
                            .accessibilityIdentifier("profile_report")
                            Button(role: .destructive) {
                                confirmBlock = true
                            } label: { Text("Block @\(p.handle)") }
                            .accessibilityIdentifier("profile_block")
                        } label: { WebIcon(name: .ellipsis_horizontal, size: 22).foregroundStyle(Theme.text) }
                        .accessibilityIdentifier("profile_menu")
                    }
                    HStack(spacing: 24) {
                        SocialStatLink(title: "Followers", count: p.followersCount,
                                       items: p.followersList,
                                       emptyText: "No followers yet.",
                                       identifier: "profile-followers",
                                       handle: p.handle, isOwn: false,
                                       profileLoaded: true)
                        SocialStatLink(title: "Following", count: p.followingCount,
                                       items: p.followingList,
                                       emptyText: "Not following anyone yet.",
                                       identifier: "profile-following",
                                       handle: p.handle, isOwn: false,
                                       profileLoaded: true)
                    }
                    HStack(spacing: 12) {
                        Button(state.isEmpty ? (p.isFollowing ? "Following" : "Follow") : state) {
                            Task {
                                state = (try? await API.shared.follow(p.handle, unfollow: p.isFollowing)) ?? state
                                profile = try? await API.shared.socialUser(p.handle)
                            }
                        }
                        .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                        NavigationLink { ChatView(toHandle: handle) } label: { Text("Message") }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("profile_message")
                    }
                    if !p.canMessage {
                        // Honest gate state (build 158): button stays
                        // (tapping opens the thread + banner), but
                        // the reason is visible before the tap.
                        Text(p.messageGate == "blocked"
                             ? "You can't message \(p.displayName)."
                             : "\(p.displayName) only accepts messages from people they follow.")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.dim)
                            .accessibilityIdentifier("profile_message_gate")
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
                } else if let loadError {
                    ErrorNote(message: loadError) {
                        Task { await load() }
                    }
                    .padding(.top, 40)
                } else {
                    // Full-width centred: the bare loader in this
                    // leading-aligned stack rendered as a narrow
                    // 27pt vertical strip at the left edge -- the
                    // "loading strip" screenshot.
                    WavyLoader().centeredLoader()
                        .frame(minHeight: 240)
                }
            }.padding(16)
        }
        .screenBackground()
        // Bottom inset for the floating mini-player + docked tab
        // bar (175 = Theme.dockContentInset, same as ProfileView /
        // SocialListView / Home). Without it the last FRIEND
        // ACTIVITY rows rest under the stack and only show while
        // scroll-holding the bounce (Excel Dec25).
        .contentMargins(.bottom, Theme.dockContentInset, for: .scrollContent)
        .sheet(isPresented: $showReport) {
            ReportSheet(handle: handle) { blocked in
                if blocked { state = "Blocked" }
            }
        }
        .confirmationDialog("Block @\(handle)?",
                            isPresented: $confirmBlock,
                            titleVisibility: .visible) {
            Button("Block", role: .destructive) {
                Task {
                    if (try? await API.shared.block(
                        user: handle, unblock: false)) != nil {
                        state = "Blocked"
                        ToastCenter.shared.show("Blocked @\(handle)")
                    } else {
                        ToastCenter.shared.show(
                            "Could not block. Try again.")
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They will not be able to message you. You can unblock in Settings.")
        }
        .navigationTitle("@\(handle)")
        .navigationBarTitleDisplayMode(.inline)
        // One back only, readable: hide the floating top chrome
        // (scrim + avatar) while pushed, real bar background so
        // the avatar cannot bleed under the back button.
        .pushedDetailChrome()
        .task {
            await load()
            // Keep the bubble live: song changes and stops show up
            // without leaving the profile. Only after a first
            // success -- a failed first load shows the error and
            // its Try again, never an endless loader (the old
            // try? left profile nil and the strip spinning
            // forever on any failure, e.g. an empty handle).
            while !Task.isCancelled, profile != nil {
                try? await Task.sleep(for: .seconds(12))
                if Task.isCancelled { break }
                if let fresh = try? await API.shared.socialUser(handle) {
                    profile = fresh
                }
            }
        }
    }
}

extension OtherProfileView {
    fileprivate func load() async {
        loadError = nil
        let clean = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            loadError = "This profile link is missing its handle."
            return
        }
        do {
            profile = try await API.shared.socialUser(clean)
            activity = (try? await API.shared.friendActivity()) ?? []
        } catch {
            if profile == nil { loadError = error.localizedDescription }
        }
    }
}

/// A tappable Followers/Following count on a profile (yours or someone
/// else's). Following includes followed artists, so there is no
/// separate Artists count. Always tappable (even before the profile
/// fetch lands / with only a cached count): the list page refetches
/// itself, like Android PeopleListScreen, instead of trusting the
/// snapshot captured at tap time.
struct SocialStatLink: View {
    let title: String
    let count: Int?
    let items: [SocialListItem]
    let emptyText: String
    let identifier: String
    /// nil = own profile (/social/me), else that user's handle.
    let handle: String?
    let isOwn: Bool
    /// False while the owning profile fetch is still in flight.
    let profileLoaded: Bool

    var body: some View {
        NavigationLink {
            SocialListView(title: title, seedItems: items,
                           seedCount: count ?? 0, emptyText: emptyText,
                           handle: handle, isOwn: isOwn,
                           seedLoaded: profileLoaded)
        } label: {
            statLabel
        }
        .buttonStyle(PlainHit())
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? "\(title), loading")
    }

    private var statLabel: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(count.map { "\($0)" } ?? "—")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.text)
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(Theme.dim)
        }
        .contentShape(Rectangle())
    }
}

/// The list behind a Followers/Following count. People open their
/// profile; artists (Following only) open the artist page.
/// Seed items render instantly; the list then refetches its own
/// profile so an early tap (cached count, profile still loading)
/// shows a loading state and fills in — never "This list is
/// private." Private is only for someone else's list after a
/// successful fetch returned a count with no items (hide_lists);
/// your own list is never private to you.
struct SocialListView: View {
    let title: String
    let emptyText: String
    let handle: String?
    let isOwn: Bool
    @State private var items: [SocialListItem]
    @State private var count: Int
    @State private var loading: Bool
    @State private var fetched: Bool
    @State private var loadError: String?

    init(title: String, seedItems: [SocialListItem], seedCount: Int,
         emptyText: String, handle: String?, isOwn: Bool,
         seedLoaded: Bool) {
        self.title = title
        self.emptyText = emptyText
        self.handle = handle
        self.isOwn = isOwn
        _items = State(initialValue: seedItems)
        _count = State(initialValue: seedCount)
        // Loading until our own fetch lands if we have nothing to
        // show yet, or the seed came from an unloaded profile.
        _loading = State(initialValue: seedItems.isEmpty && (!seedLoaded || seedCount > 0))
        _fetched = State(initialValue: false)
    }

    private var isFollowing: Bool { title == "Following" }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                if items.isEmpty && loading {
                    HStack(spacing: 10) {
                        WavyLoader().tint(.white)
                        Text("Loading \(title.lowercased())…")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.dim)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 24)
                    .accessibilityIdentifier("social-list-loading")
                } else if items.isEmpty, let loadError {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(loadError)
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.dim)
                        Button("Try again") { Task { await load() } }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Theme.surfaceHi, in: Capsule())
                            .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 24)
                } else if items.isEmpty {
                    Text(emptyMessage)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.dim)
                        .padding(.horizontal, 16)
                        .padding(.top, 24)
                } else {
                    ForEach(items) { item in
                        row(item)
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .screenBackground()
        .contentMargins(.bottom, Theme.dockContentInset, for: .scrollContent)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .pushedDetailChrome()
        .themisPullRefresh { await load() }
        .task { await load() }
    }

    private var emptyMessage: String {
        if count == 0 { return emptyText }
        // Count with no items after a successful fetch: someone
        // else hiding their lists. Own list can never be private
        // to its owner (server can_lists is always true for self),
        // so own empty+count is a load inconsistency, not privacy.
        if !isOwn && fetched { return "This list is private." }
        return "Couldn’t load \(title.lowercased()). Pull to try again."
    }

    private func load() async {
        if items.isEmpty { loading = true }
        loadError = nil
        do {
            let profile: SocialProfile
            if let handle, !handle.isEmpty {
                profile = try await API.shared.socialUser(handle)
            } else {
                profile = try await API.shared.socialMe()
            }
            items = isFollowing ? profile.followingList : profile.followersList
            count = isFollowing ? profile.followingCount : profile.followersCount
            fetched = true
        } catch {
            if items.isEmpty {
                loadError = "Couldn’t load \(title.lowercased()). Check your connection and try again."
            }
        }
        loading = false
    }

    @ViewBuilder
    private func row(_ item: SocialListItem) -> some View {
        if item.isArtist {
            Button {
                ActionCenter.shared.openArtist(item.artistName)
            } label: {
                rowLabel(item)
            }
            .buttonStyle(PlainHit())
            .accessibilityIdentifier("social-list-row")
            .accessibilityLabel("\(item.title), Artist")
        } else if let handle = item.handle, !handle.isEmpty {
            NavigationLink {
                OtherProfileView(handle: handle)
            } label: {
                rowLabel(item)
            }
            .buttonStyle(PlainHit())
            .accessibilityIdentifier("social-list-row")
            .accessibilityLabel("\(item.title), @\(handle)")
        } else {
            rowLabel(item)
        }
    }

    private func rowLabel(_ item: SocialListItem) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Theme.surfaceHi).frame(width: 44, height: 44)
                if !item.picture.isEmpty, let url = API.mediaURL(item.picture) {
                    Artwork(url: url).frame(width: 44, height: 44).clipShape(Circle())
                } else {
                    Text(String(item.title.prefix(1)).uppercased())
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Theme.text)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(item.subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
            }
            Spacer()
            WebIcon(name: .chevron_forward, size: 14)
                .foregroundStyle(Theme.dim)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }
}
