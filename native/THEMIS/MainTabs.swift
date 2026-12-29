import SwiftUI

struct MainTabs: View {
    @State private var player = Player.shared
    @State private var nav = Navigation.shared
    @State private var gate = SocialGate.shared
    @State private var badges = MessageBadges.shared
    /// False until the first gate refresh lands, so an already-revealed
    /// inbox at cold launch never triggers a permission prompt.
    @State private var gateSettled = false
    @State private var showNowPlaying = false
    @Namespace private var playerNamespace
    @State private var showDownloads = false
    @State private var downloads = DownloadStore.shared
    @State private var actions = ActionCenter.shared
    @State private var library = LibraryState.shared
    @StateObject private var share = ShareCenter.shared
    @State private var tasteCode: SocialCode?
    @State private var collabCode: SocialCode?
    @State private var blendCode: SocialCode?
    @State private var circleCode: SocialCode?
    @State private var deepPlaylist: DeepPlaylistRef?
    @Environment(\.scenePhase) private var scenePhase

    /// Six tabs overflow iOS's five-tab limit: Inbox + You live
    /// inside UITabBarController's "More" navigation controller,
    /// whose own bar (dim chevron, label "More" -- build 129
    /// hierarchy dump, frame 16,62,44,44) sits above those tabs'
    /// stacks. That is the second back on every Profile/Inbox
    /// push and the stray chevron on their roots; tabs 1-4 never
    /// had it. The custom pill selects tabs directly, so the
    /// More list is never shown -- hide its bar for good.
    private func hideMoreNavigationBar() {
        DispatchQueue.main.async {
            guard let scene = UIApplication.shared.connectedScenes
                    .compactMap({ $0 as? UIWindowScene }).first,
                  let root = scene.windows.first(where: { $0.isKeyWindow })?
                    .rootViewController else { return }
            func findTabBar(_ vc: UIViewController) -> UITabBarController? {
                if let tab = vc as? UITabBarController { return tab }
                for child in vc.children {
                    if let found = findTabBar(child) { return found }
                }
                if let presented = vc.presentedViewController {
                    return findTabBar(presented)
                }
                return nil
            }
            guard let tabBar = findTabBar(root) else { return }
            let more = tabBar.moreNavigationController
            more.setNavigationBarHidden(true, animated: false)
            more.navigationBar.isHidden = true
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $nav.tab) {
                HomeView()
                    .tabItem { Label { Text("Home") } icon: { WebIcon(name: .home_outline, size: 20) } }
                    .tag(Navigation.Tab.home)
                    .toolbar(.hidden, for: .tabBar)
                DiscoverView()
                    .tabItem { Label { Text("Discover") } icon: { WebIcon(name: .compass_outline, size: 20) } }
                    .tag(Navigation.Tab.discover)
                    .toolbar(.hidden, for: .tabBar)
                SearchView()
                    .tabItem { Label { Text("Search") } icon: { WebIcon(name: .search_outline, size: 20) } }
                    .tag(Navigation.Tab.search)
                    .toolbar(.hidden, for: .tabBar)
                LibraryView()
                    .tabItem { Label { Text("Library") } icon: { WebIcon(name: .library_outline, size: 20) } }
                    .tag(Navigation.Tab.library)
                    .toolbar(.hidden, for: .tabBar)
                if gate.revealed {
                    NavigationStack { ChatView() }
                        .tabItem { Label { Text("Messages") } icon: { WebIcon(name: .chatbubble_outline, size: 20) } }
                        .tag(Navigation.Tab.inbox)
                        .toolbar(.hidden, for: .tabBar)
                }
                ProfileView()
                    .tabItem { Label { Text("You") } icon: { WebIcon(name: .person_outline, size: 20) } }
                    .tag(Navigation.Tab.you)
                    .toolbar(.hidden, for: .tabBar)
            }
            .toolbar(.hidden, for: .tabBar)
            .viewEnter(on: nav.tab)
            .onAppear { hideMoreNavigationBar() }
            .onChange(of: nav.tab) { _, _ in hideMoreNavigationBar() }
            .onChange(of: gate.revealed) { _, _ in hideMoreNavigationBar() }

            // The web's floating glass bar: it covers the page rather than
            // pushing it down, and every tab shares the same search text.
            // A pushed page has its own navigation bar; the scrim used to
            // sit on top of it and dim the back button to almost nothing.
            // On ANY pushed page (chat, profile, playlist, artist)
            // the top chrome is REMOVED, not just faded: opacity 0
            // kept the search field holding keyboard focus (its Done
            // toolbar and Cancel bled into chat) and never hid the
            // liquid-glass circles, so the floating back/gear/avatar
            // sat beside the page's own back button -- two backs.
            // Removal resigns focus and leaves one back: the page's.
            if !nav.isPushed && !nav.showDJ && !nav.showCircle && !nav.showBlend && nav.tab != .home { // Bundle196: no floating top chrome on Home at all
                // Bundle 187 (Excel Dec 27): no scrim on Home.
                // GlassTopBar shows nothing on Home (spacers
                // only -- the avatar/chips row lives in the
                // scroll content), so the 118pt gradient only
                // dimmed that row. Other tabs keep it: Search
                // field / floating avatar sit over content.
                // Bundle189: no scrim over Messages either -- it
                // dimmed the bell row to near-invisible (Excel
                // screenshot). Header is in-flow, nothing floats.
                if nav.tab != .home && nav.tab != .inbox {
                    TopScrim()
                }

                // Build 103: no full-screen VStack+Spacer overlay.
                // A Spacer leaf stretched over the whole page is a
                // hit-test surface between the finger and every
                // ScrollView under it; alignment frames claim no
                // area of their own, only the bar itself taps.
                GlassTopBar()
                    .padding(.top, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: .top)
            }

            // Bundle 185: the tab bar is DOCKED to the bottom edge
            // (full width, background through the safe area); the
            // mini player still floats as a rounded card directly
            // above it with the same 8pt gap as the old pill stack.
            // Bottom scrim: history/list rows used to bleed through
            // the glass mini-player + tab pill and read as overlap.
            // Fade content out behind the stack instead.
            // No scrim in a thread: it dimmed the composer/messages.
            // Bundle189 (Excel Dec 27: tab + miniplayer stationed
            // on every part of the app): the dock no longer hides
            // for Circle/Blend/DJ overlays -- they render below it
            // (zIndex 3) with their own bottom inset. Only a chat
            // thread (composer owns the bottom) removes it.
            if !nav.chatPushed {
                // Same build-103 rule: gradient pinned by alignment,
                // never a Spacer stack over the scroll surface, and
                // the whole scrim is touch-transparent.
                // Bundle201 (Excel): previous miniplayer back,
                // scrim as before (pre-197): 175pt @0.88 behind
                // the solid cover-tint bar.
                LinearGradient(colors: [.clear, Color.black.opacity(0.88)],
                               startPoint: .top, endPoint: .bottom)
                    // 175 = dock stack top (120 above safe area
                    // + 34 safe) + 21 fade above it, as the old
                    // 190 was over the floating stack (169 + 21).
                    .frame(height: 175)
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: .bottom)
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
            }

            VStack(spacing: 8) {
                // Global download queue pill (Inkmic pattern): progress
                // + pause/resume for the whole queue, on every tab,
                // above the mini player. A chat thread owns the bottom
                // (composer), so it hides there like the mini player.
                if !nav.chatPushed, downloads.pillVisible {
                    DownloadQueuePill { showDownloads = true }
                        .padding(.horizontal, 12)
                }
                // Mini-player everywhere except inbox/chat thread
                // (Excel: only inbox hides it), Discover included.
                // No mini player in a chat thread: it stacked
                // under the composer and floated over the keyboard.
                if player.hasTrack && !showNowPlaying && !nav.chatPushed {
                    MiniPlayer(namespace: playerNamespace) { showNowPlaying = true }
                        .padding(.horizontal, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                // A chat thread owns the bottom (composer + send);
                // the docked tab bar returns when the thread pops.
                // No horizontal/bottom padding on the stack: the
                // tab bar spans the full width and its background
                // runs through the safe area to the bottom edge;
                // the floating pieces carry their own 12pt margins.
                if !nav.chatPushed {
                    CustomTabBar()
                }
            }
            // The margins, the gap and the padding around the bar are
            // transparent, so a tap there used to fall through to the list
            // underneath and switch to whatever track was below it. A clear
            // background over the whole padded area swallows those taps,
            // and the empty tap gesture makes the claim explicit: this stack
            // owns every tap inside its frame, buttons included, so nothing
            // reaches the list below it. (A Button's action still fires —
            // the gesture here does nothing, it only stops the fall-through.)
            // The claim lives on a clear *background*, behind the buttons.
            // As a gesture on the stack itself it competed with every
            // tab and mini-player button inside it, which is why they
            // sometimes needed a second press.
            .background {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {}
            }

            // Above Circle/Blend/DJ/drawer overlays (zIndex 3),
            // below the full player (5) and modal share/action
            // sheets (6): those are the only covers left.
            .zIndex(4)
            // Offline: stop hiding it and offer the downloads instead
            // of letting every screen retry a dead connection.
            if Connectivity.shared.isOffline && !nav.chatPushed {
                Button { showDownloads = true } label: {
                    HStack(spacing: 8) {
                        WebIcon(name: .download_outline, size: 16)
                            .foregroundStyle(Theme.text)
                        Text("You're offline — your downloads are ready")
                            .font(.themis(13.5, weight: .bold))
                            .foregroundStyle(Theme.text)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    // Bundle 185 glass audit: floating pill, so
                    // barGlass like the toast -- surfaceHi was
                    // in-flow translucent with no blur/glass.
                    .barGlass(Capsule())
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                }
                .buttonStyle(PlainHit())
                .padding(.bottom, downloads.hasPending || !downloads.failedItems.isEmpty ? 200 : 135)
                .zIndex(9)
            }

            // The confirmation toast: "Added to X", "Downloaded", ...
            // It sits above the tab bar so it is seen after the sheet closes.
            // zIndex 10 puts it above the full player (zIndex 5) and the
            // action sheet: a download started from the player must still
            // show its "Downloading…" popup.
            if let message = ToastCenter.shared.message {
                HStack(spacing: 8) {
                    if let icon = ToastCenter.shared.icon {
                        WebIcon(name: icon, size: 15)
                            .foregroundStyle(Theme.text)
                    }
                    Text(message)
                        .font(.themis(14, weight: .medium))
                        .foregroundStyle(Theme.text)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                // iOS glass pill, not a solid dark Android toast.
                // Bundle 185 glass audit: barGlass (dark tint
                // 0.78 + clear glass / material, flat #1a1a1a in
                // Classic) -- liquidGlass's white 0.18 fill had
                // no blur on any iOS and washed white text out
                // over light content.
                .barGlass(Capsule())
                .modifier(PrismWarpGlass(shape: Capsule(), wash: false))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
                .padding(.bottom, downloads.hasPending || !downloads.failedItems.isEmpty ? 200 : 135)
                .allowsHitTesting(false)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(10)
            }

            // The action sheet is an overlay, not a system sheet, so a tap
            // on the dimmed area outside it closes it.
            if let track = actions.track {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture { actions.track = nil }
                VStack {
                    Spacer()
                    TrackActionSheet(track: track)
                        // Bundle 187: ... menu is a Liquid Glass
                        // panel in Glass mode, flat Classic.
                        .menuGlass(RoundedRectangle(cornerRadius: Theme.sheetRadius, style: .continuous),
                                   glassOpacity: 0.55,
                                   classicFill: Theme.surface)
                        // The sheet's ScrollView takes all the height it is
                        // offered; 72% of the screen was still too big.
                        .frame(maxHeight: UIScreen.main.bounds.height * 0.58)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                // Modal exception: ... menu dims the dock under it.
                .zIndex(6)
            }

            // The in-app share preview page (Spotify-style), above the
            // action sheet. It lives here and in the player, so sharing
            // works from either place.
            if let preview = share.preview {
                SharePreviewView(preview: preview)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    // Modal exception: share export covers the dock.
                    .zIndex(6)
            }

            // The lyrics picker, above the share preview.
            if let picker = share.lyricsPicker {
                LyricsPickerView(data: picker)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(6)
            }

            // The full player is an overlay in this hierarchy, not a
            // fullScreenCover, so the artwork can morph from the mini
            // player into the big cover (matchedGeometryEffect, Apple
            // Music style). The morph carries the movement; the rest
            // fades in around it.
            if showNowPlaying {
                NowPlayingView(namespace: playerNamespace, onClose: { showNowPlaying = false })
                    .transition(.opacity)
                    .zIndex(5)
            }
            // DJ mode overlay at MainTabs level (build 146 fix):
            // presented from Home it sat under the floating top bar
            // and tab pill, so the DJ close pill was not hittable.
            // Bundle 178: DJ overlay only if the flag flips
            // back; Circle/Blend take the same overlay slot.
            if FeatureFlags.djEnabled && nav.showDJ {
                DJView()
                    .transition(.opacity)
                    // Bundle189: below the stationed dock (4).
                    .zIndex(3)
            }
            if nav.showCircle {
                CircleView(onClose: { nav.showCircle = false })
                    .transition(.opacity)
                    // Bundle189: below the stationed dock (4);
                    // CircleView carries the dock bottom inset.
                    .zIndex(3)
            }
            if nav.showBlend {
                BlendView(blendId: nav.blendId,
                          onClose: { nav.showBlend = false })
                    .transition(.opacity)
                    // Bundle189: below the stationed dock (4);
                    // BlendView carries the dock bottom inset.
                    .zIndex(3)
            }
            if nav.showProfileDrawer {
                ProfileDrawerView()
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    // Bundle189: dock stays stationed over the
                    // drawer dim; a tab tap closes the drawer.
                    .zIndex(3)
            }
        }
        // The tab pill/mini player must not float above the keyboard,
        // but a chat composer must ride on it. Ignoring the keyboard
        // safe area unconditionally left the composer stranded under
        // the keyboard (or floating with a gap) while typing.
        .ignoresSafeArea(.keyboard, edges: nav.chatPushed ? [] : .bottom)
        .sheet(item: Binding(get: { actions.artist.map(ArtistRef.init) },
                             set: { actions.artist = $0?.name })) { ref in
            NavigationStack {
                ArtistView(name: ref.name)
            }
            .sheetDock()
            .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showDownloads) {
            DownloadsView()
                .sheetDock()
                .preferredColorScheme(.dark)
        }
        .animation(.easeOut(duration: 0.22), value: player.hasTrack)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: downloads.hasPending)
        .animation(Transitions.player, value: showNowPlaying)
        .animation(Transitions.sheet, value: nav.showProfileDrawer)
        // Bundle192: overlay sheets/toast actually animate now
        // (transitions existed with nothing driving them, so
        // the ... menu/share/lyrics picker snapped in).
        .animation(Transitions.sheet, value: actions.track?.id)
        .animation(Transitions.sheet, value: share.preview?.id)
        .animation(Transitions.sheet, value: share.lyricsPicker?.id)
        .animation(Transitions.sheet, value: ToastCenter.shared.message)
        .onOpenURL { url in
            if handleDeepLink(url) { return }
            guard url.scheme == "themis" else { return }
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let code = items.first { $0.name == "code" }?.value
                ?? items.first { $0.name == "c" }?.value ?? ""
            switch url.host {
            case "toggle-play":
                // Widget play button: toggle (or resume the last track
                // when nothing is loaded) and show the player.
                player.toggleOrResumeLast()
                showNowPlaying = true
            case "play", "resume-last":
                // Widget resume (logo / lock screen): always play the
                // last track, never toggle off. resume() restores the
                // last-played song when nothing is loaded.
                player.resume()
                showNowPlaying = true
            case "pause":
                player.pause()
            case "next":
                player.widgetNext()
            case "previous", "prev":
                player.widgetPrevious()
            case "nowplaying":
                showNowPlaying = true
            case "taste":
                if !code.isEmpty { tasteCode = SocialCode(value: code) }
            case "collab":
                if !code.isEmpty { collabCode = SocialCode(value: code) }
            case "blend":
                // Bundle191: themis://blend?code= was unhandled --
                // tapping Open in THEMIS on a Blend invite did
                // nothing (Excel Dec 27, both devices).
                if !code.isEmpty { blendCode = SocialCode(value: code) }
            case "circle":
                if !code.isEmpty { circleCode = SocialCode(value: code) }
            default:
                break
            }
        }
        // Universal Links land here once paid signing + the applinks
        // entitlement exist; the parser is the same one themis:// uses.
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL { _ = handleDeepLink(url) }
        }
        .sheet(item: $deepPlaylist) { ref in
            NavigationStack {
                PlaylistView(playlistId: ref.id, fallbackName: ref.name)
            }
            .sheetDock()
            .preferredColorScheme(.dark)
        }
        .sheet(item: $tasteCode) { ref in
            NavigationStack {
                TasteMatchView(initialCode: ref.value)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { tasteCode = nil }
                        }
                    }
            }
            .sheetDock()
            .preferredColorScheme(.dark)
        }
        .sheet(item: $blendCode) { ref in
            BlendView(initialCode: ref.value) { blendCode = nil }
                .sheetDock()
                .preferredColorScheme(.dark)
        }
        .sheet(item: $circleCode) { ref in
            CircleView(initialCode: ref.value) { circleCode = nil }
                .sheetDock()
                .preferredColorScheme(.dark)
        }
        .sheet(item: $collabCode) { ref in
            CollabJoinView(initialCode: ref.value) { playlist in
                nav.libraryVersion += 1
                nav.tab = .library
                nav.query = ""
                _ = playlist
            }
            .sheetDock()
            .preferredColorScheme(.dark)
        }
        .task {
            await library.refresh(); await gate.refresh(); await badges.refresh()
            await NotificationCentre.shared.refresh()
            gateSettled = true
            // Inbox already revealed from a previous session: this is
            // the permission moment. onChange(of: gate.revealed) never
            // fires for a flag that was true at launch, and a user who
            // never opens the inbox was never asked -- so no banners,
            // no app-icon badge, ever.
            if gate.revealed { badges.noteInboxRevealed() }
            // Ask once after sign-in at first MainTabs appearance
            // (Excel wants the ask): a listener whose inbox never
            // reveals was never asked, so banners/badge never worked.
            // No-op unless status is still notDetermined.
            badges.requestPermissionIfNeeded()
        }
        // Poll the gate so a first incoming message reveals the Inbox
        // tab live, without waiting for a tab change (Android: 30s too).
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                if Task.isCancelled { break }
                await gate.refresh()  // both ways: reveal on first message, hide if server says false
                await badges.refresh()
                // Shares/followers ride the same 15s poll so their
                // badge + local banner are as live as messages.
                await NotificationCentre.shared.refresh()
                // Reading the inbox right now: anything that just
                // landed counts as read, badge stays cleared.
                if nav.tab == .inbox, badges.unread > 0 { await badges.markRead() }
            }
        }
        .onChange(of: showNowPlaying) { _, showing in
            // Bundle 183: the full player covers Discover
            // without disappearing it -- signal the cover so
            // its preview stops (prior song resumes) instead
            // of sounding under the player, and restarts the
            // settled page when the player closes back onto it.
            nav.discoverCovered = showing && nav.tab == .discover
        }
        .onChange(of: nav.tab) { _, tab in
            // Belt and braces (bundle 183): leaving Discover
            // stops a Discover-owned preview here too, even if
            // DiscoverView's own leave path was missed. Owner-
            // scoped, so a note/recap preview is untouched.
            if tab != .discover {
                player.stopSongPreview(owner: .discover)
                nav.discoverCovered = false
            }
            Task {
                await gate.refresh()
                if tab == .inbox {
                    badges.noteInboxOpened()
                    await badges.markRead()
                } else {
                    // Leaving the inbox ends the row-badge snapshot;
                    // a thread left pushed on another tab must not
                    // keep the pill hidden either.
                    badges.clearCapturedBySender()
                    nav.chatDepth = 0
                    await badges.refresh()
                }
            }
        }
        .onChange(of: gate.revealed) { _, revealed in
            if !revealed, nav.tab == .inbox { nav.tab = .you }
            // Reveal during use (first message / new follow) is the
            // moment to ask for notification permission -- not cold
            // launch, where gateSettled is still false.
            if revealed, gateSettled { badges.noteInboxRevealed() }
        }
        .onChange(of: scenePhase) { _, phase in
            // Back from Instagram, a call or the lock screen: if the session
            // was taken away, this is the moment it is free again.
            if phase == .active {
                Task { await gate.refresh(); await badges.refresh(); await NotificationCentre.shared.refresh() }
                Task { await badges.refreshPermissionStatus() }
                downloads.nudgeQueue()
                player.resumeIfInterrupted()
                // Opening the app must never silence intended
                // playback: re-verify session/output on return.
                player.ensureAudibleAfterOpen()
                // Widget tap woke the app: act on its command at once
                // instead of waiting up to 0.5s for the poll timer.
                player.checkWidgetCommands()
            } else if phase == .background {
                // Re-arm background refresh on the way out too, not
                // only at launch / inside the handler: a session
                // that never relaunches still gets woken to poll.
                AppDelegate.scheduleBackgroundRefresh()
            }
        }
        .onChange(of: nav.showSettings) { _, showing in
            if !showing { nav.libraryVersion += 1 }
        }
        .sheet(isPresented: $nav.showSettings) {
            SettingsView(onLibraryChanged: { nav.libraryVersion += 1 })
                .sheetDock()
                .preferredColorScheme(.dark)
        }

    }
}

/// A playlist opened from a share link, wrapped for `.sheet(item:)`.
struct DeepPlaylistRef: Identifiable {
    let id: String
    let name: String
}

extension MainTabs {
    /// Share deep links, both forms:
    ///   https://playthemis.xyz/s/track?title=&artist=&v= (dkit host still parsed)
    ///   themis://track?title=&artist=&v=   (landing Open button)
    /// and /s/artist, /s/playlist, /s/album likewise. Returns true when
    /// the URL was a share link (handled or deliberately ignored).
    func handleDeepLink(_ url: URL) -> Bool {
        let kind: String?
        // Path form carries the id: /s/track/<videoId> (and
        // themis://track/<videoId>); query form is /s/track?title=&v=.
        var pathId = ""
        if url.scheme == "themis" {
            kind = url.host
            pathId = String(url.path.dropFirst())
        } else if url.scheme == "https",
                  url.host == "playthemis.xyz" || url.host == "themis.dkit.name.ng",
                  url.path.hasPrefix("/b/") || url.path.hasPrefix("/c/") {
            kind = url.path.hasPrefix("/b/") ? "blend" : "circle"
            pathId = String(url.path.dropFirst(3))
        } else if url.scheme == "https",
                  url.host == "playthemis.xyz" || url.host == "themis.dkit.name.ng",
                  url.path.hasPrefix("/s/") {
            let rest = String(url.path.dropFirst(3))
            let parts = rest.split(separator: "/", maxSplits: 1)
            kind = parts.first.map(String.init)
            if parts.count > 1 { pathId = String(parts[1]) }
        } else {
            kind = nil
        }
        guard let kind, ["track", "artist", "playlist", "album",
                          "blend", "circle", "taste", "collab"].contains(kind)
        else { return false }
        let q = Dictionary(
            (URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems ?? []).compactMap { item in
                    item.value.map { (item.name, $0) }
                },
            uniquingKeysWith: { first, _ in first })
        switch kind {
        case "blend", "circle", "taste", "collab":
            let code = [q["code"] ?? "", q["c"] ?? "", pathId]
                .first { !$0.isEmpty } ?? ""
            if !code.isEmpty {
                switch kind {
                case "blend": blendCode = SocialCode(value: code)
                case "circle": circleCode = SocialCode(value: code)
                case "taste": tasteCode = SocialCode(value: code)
                default: collabCode = SocialCode(value: code)
                }
            }
        case "artist":
            let name = (q["name"] ?? "").trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { actions.openArtist(name) }
        case "playlist":
            let id = (q["id"] ?? "").trimmingCharacters(in: .whitespaces)
            if !id.isEmpty {
                deepPlaylist = DeepPlaylistRef(id: id, name: q["name"] ?? "Playlist")
            }
        case "album":
            // Albums live on the artist page / in search; land on the
            // search results for "<album> <artist>".
            let query = [q["name"] ?? "", q["artist"] ?? ""]
                .joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if !query.isEmpty { nav.tab = .search; nav.query = query }
        default: // track
            let title = (q["title"] ?? "").trimmingCharacters(in: .whitespaces)
            let artist = (q["artist"] ?? "").trimmingCharacters(in: .whitespaces)
            let vid = ((q["v"]?.isEmpty == false ? q["v"]! : pathId)).filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
            if !vid.isEmpty {
                player.playSingle(Track(
                    id: vid, videoId: vid,
                    title: title.isEmpty ? "Shared song" : title,
                    artist: artist.isEmpty ? "THEMIS" : artist))
                showNowPlaying = true
            } else if !title.isEmpty {
                // No video id in the link: resolve through the same
                // catalogue search the Search tab uses, play the top hit.
                Task {
                    let payload = try? await API.shared.search(
                        "\(title) \(artist)", similar: false)
                    if let hit = payload?.results.first(where: { $0.isPlayable }) {
                        player.playSingle(hit)
                        showNowPlaying = true
                    } else {
                        nav.tab = .search
                        nav.query = "\(title) \(artist)"
                    }
                }
            }
        }
        return true
    }
}

/// The web bar (#bar) at phone width: below 899px the seek row, the
/// Lyrics/Queue pills, mute + volume, Like, Shuffle and Repeat are all
/// hidden, so the phone bar is just art + title/artist + Prev/Play/Next,
/// with the hairline progress underneath. (The old mini player copied the
/// desktop bar, which is why the pills wrapped and the bar was crowded.)
struct MiniPlayer: View {
    @State private var player = Player.shared
    @State private var nav = Navigation.shared
    /// Bundle203: heart in the old Previous slot (play/next
    /// remain; swipe right on the bar still goes previous).
    @State private var library = LibraryState.shared
    /// Bundle 178: observed so the Circle chip appears/leaves
    /// with the room, not on the next player re-render.
    @State private var circle = CircleStore.shared
    /// Bundle 185: deep tint from the current cover
    /// (UIImage.deepTintColor), nil until art loads / on
    /// failure -- then the bar keeps solid #1a1a1a.
    /// Bundle201: restored with the pre-197 miniplayer.
    @State private var coverTint: Color?
    var namespace: Namespace.ID
    var onOpen: () -> Void

    /// Progress shown in the mini bar: the player's position. The bar
    /// is display-only -- tapping it must never seek (the user kept
    /// moving the duration by accident). The full player's scrubber
    /// still seeks; this bar does nothing on tap.
    private var miniProgress: Double {
        let total = max(player.displayDuration, 1)
        return min(1, max(0, player.position / total))
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            // Art + titles + the empty middle are ONE open-player
            // button. This used to be an onTapGesture on the whole
            // bar with the transport buttons inside it: the parent
            // tap and a child button compete for the same touch,
            // so taps meant to open the player landed on
            // play/pause (and control taps could also open).
            // Sibling buttons cannot steal each other's taps:
            // only the controls pause/skip, everything else opens.
            Button { onOpen() } label: {
            // Alignment only (Excel mockup): cover + title/artist sit
            // vertically centered in the pill, level with the controls.
            // One HStack label (art, titles, spacer) so nothing can
            // top-align inside the button; no size/design change.
            HStack(alignment: .center, spacing: 12) {
                Artwork(url: player.current?.artURL(size: 240), fallbacks: player.current?.artFallbacks ?? [], placeholderInitial: player.current?.displayTitle)
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius, style: .continuous))
                    .matchedGeometryEffect(id: "playerArt", in: namespace)
                VStack(alignment: .leading, spacing: 1) {
                    Text(player.current?.title ?? "")
                        .font(.themis(15.5, weight: .medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        // (1.17dk) Legibility over a light card scrolling
                        // behind the bar: a soft text shadow, never an
                        // opaque fill. The bar itself is clear glass now.
                        .shadow(color: .black.opacity(0.4), radius: 2, x: 0, y: 1)
                    Text(player.current?.artist ?? "")
                        .font(.themis(13.5))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.4), radius: 2, x: 0, y: 1)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            .buttonStyle(PlainHit())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityIdentifier("miniplayer-open")
            .accessibilityLabel("Open player, \(player.current?.title ?? "") by \(player.current?.artist ?? "")")
            // Build 164 (Excel pick B): after a DJ session this
            // session, a white-circle wave button immediately
            // before Previous, vertically centred in the pill --
            // the placement from before the build 163 edge move.
            // Black waveform, NO DJ text. Tap = DJ Switch from
            // wherever you are: song switches, Brian talks again,
            // no screen opens. Absent before any DJ use.
            // Bundle 178: in a Circle, the miniplayer carries
            // a rings + count chip; tap reopens the room (leave
            // lives there). Replaces the DJ wave's slot.
            if circle.room != nil {
                Button { Haptics.light(); nav.showCircle = true } label: {
                    HStack(spacing: 6) {
                        // Bundle 184 (Excel Dec 26): rings + count
                        // only, no "Circle" text / people mark --
                        // same overlapping rings as the Home card.
                        ZStack {
                            Circle().stroke(Color.black, lineWidth: 1.5)
                                .frame(width: 14, height: 14)
                                .offset(x: -4)
                            Circle().stroke(Color.black.opacity(0.45), lineWidth: 1.5)
                                .frame(width: 14, height: 14)
                                .offset(x: 4)
                        }
                        .frame(width: 22, height: 14)
                        Text("\(circle.memberCount)")
                            .font(.themis(12, weight: .bold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(Capsule().fill(Color.white))
                    .contentShape(Capsule())
                }
                .buttonStyle(PlainHit())
                .accessibilityIdentifier("miniplayer-circle-chip")
                .accessibilityLabel("In a Circle, \(circle.memberCount) listening")
            }
            if FeatureFlags.djEnabled && nav.djUsedThisSession {
                Button { Haptics.light(); DJSwitch.perform() } label: {
                    Image(systemName: "waveform")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white))
                        .contentShape(Circle())
                }
                .buttonStyle(PlainHit())
                .accessibilityIdentifier("miniplayer-dj-wave")
                .accessibilityLabel("DJ Switch")
            }
            // Bundle203 (Excel): heart replaces Previous in the
            // miniplayer -- play/next remain, and swipe right on
            // the bar still goes to the previous track. Filled =
            // in Liked Songs, outline = not; same toggle (and
            // toast) as the full player heart.
            Button {
                Haptics.medium()
                if let track = player.current {
                    Task { await library.toggleLike(track) }
                }
            } label: {
                WebIcon(name: player.current.map {
                            library.isLiked($0) ? .heart : .heart_outline
                        } ?? .heart_outline, size: 20)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .heartSpinSplash(player.current.map {
                        library.isLiked($0) } ?? false)
            }
            .buttonStyle(PlainHit())
            .accessibilityIdentifier("miniplayer-like")
            .accessibilityLabel(player.current.map {
                library.isLiked($0) ? "Remove from Liked Songs" : "Like"
            } ?? "Like")
            Button { Haptics.light(); player.toggle() } label: {
                // Build 166 (Excel): no wave-bars loading animation
                // in the miniplayer transport -- always play/pause
                // (pause while loading/buffering too; tap pauses).
                Group {
                    if player.showsPauseIcon {
                        WebIcon(name: .pause24, size: 24).foregroundStyle(.white)
                    } else {
                        WebIcon(name: .play24, size: 24).foregroundStyle(.white)
                    }
                }
                .id(player.showsPauseIcon ? "pause" : "play")
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .animation(.easeInOut(duration: 0.18), value: player.showsPauseIcon)
                .playPauseMorph(player.showsPauseIcon)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
            .accessibilityIdentifier("miniplayer-play-pause")
            .accessibilityLabel("Play or pause")
            Button { Haptics.light(); player.next() } label: {
                WebIcon(name: .play_forward, size: 20)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
            .accessibilityLabel("Next")
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity).frame(height: Theme.dockMiniHeight)
        // Bundle202 (Excel): build188 miniplayer pill exact --
        // deep cover tint radius 10, dimmed glass at 0.86
        // (188 barGlass), hairline, #1a1a1a fallback, Classic
        // solid. 201 restored the shape but barGlass had been
        // flattened solid in 192, so the glass was missing.
        .miniGlass188(RoundedRectangle(cornerRadius: 10, style: .continuous),
                  tint: coverTint
                      ?? Color(red: 0x1A / 255, green: 0x1A / 255,
                               blue: 0x1A / 255),
                  glassOpacity: 0.86)
        .animation(.easeInOut(duration: 0.35), value: coverTint)
        .task(id: player.current?.id) {
            coverTint = nil
            guard let track = player.current else { return }
            if let image = await ImageStore.shared.firstImage(
                candidates: [track.artURL(size: 240)]
                    + track.artFallbacks),
               !Task.isCancelled,
               player.current?.id == track.id {
                coverTint = image.deepTintColor
            }
        }
        .modifier(PrismWarpGlass(shape: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous), wash: false))
        // A horizontal swipe on the bar changes the song: left for
        // next, right for previous. Simultaneous, so it never
        // blocks the open button or the transport buttons; the
        // 30pt minimum keeps a plain tap opening the player
        // instead of changing the track.
        .simultaneousGesture(
            DragGesture(minimumDistance: 30, coordinateSpace: .local)
                .onEnded { value in
                    if value.translation.width < -40 {
                        Haptics.light(); player.next()
                    } else if value.translation.width > 40 {
                        Haptics.light(); player.previous()
                    }
                }
        )
        // Build 163 (Excel): progress back DOWN on the bottom
        // edge, where it was before build 162 moved it to the
        // top. The brighter 162 fill + faint track stay; only
        // the position reverts. Display only -- no seek on tap.
        .overlay(alignment: .bottom) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.14))
                    Rectangle()
                        .fill(Color.white.opacity(0.9))
                        .frame(width: geo.size.width * miniProgress)
                }
            }
            .frame(height: 2.5)
            .padding(.horizontal, 14)
            .padding(.bottom, 1)
            .allowsHitTesting(false)
        }
        // No seek strip here any more: the 2pt bar above is display
        // only. The old 18pt clear strip over the bottom edge sought
        // on tap/drag, so tapping the mini player moved the duration.
        // Tapping the bar now just opens the full player (the
        // open button above); seeking lives in the full player's
        // scrubber.
        .shadow(color: .black.opacity(0.45), radius: 18, y: 6)
    }
}


/// Sheets are separate presentations above MainTabs, so the root
/// dock is covered by every system sheet. Bundle189 (Excel Dec 27:
/// tab + miniplayer stationed on every part of the app): large
/// content sheets carry the whole dock -- miniplayer pill over the
/// docked tab bar, same geometry as MainTabs. A tab tap dismisses
/// the sheet and switches; the miniplayer tap dismisses back to
/// the page (the root miniplayer is right there). Small/modal
/// sheets (share, action menu, speed, report, camera, cover
/// picker) stay dock-free: they dim the dock and return it on
/// dismiss. Keyboard up hides the sheet dock instead of riding
/// above the keyboard (Excel Dec 25, import sheet).
struct SheetDock: ViewModifier {
    @State private var player = Player.shared
    @State private var nav = Navigation.shared
    @State private var keyboardUp = false
    @Namespace private var ns
    @Environment(\.dismiss) private var dismiss
    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if !keyboardUp {
                VStack(spacing: 8) {
                    if player.hasTrack {
                        MiniPlayer(namespace: ns) { dismiss() }
                            .padding(.horizontal, 12)
                    }
                    CustomTabBar(onSelect: { tab in
                        dismiss()
                        nav.tab = tab
                    })
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: keyboardUp)
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
    }
}
extension View {
    func sheetDock() -> some View { modifier(SheetDock()) }
    /// Pre-189 name (miniplayer only). Existing call sites
    /// (Library downloads/taste/import/smart, TrackActions song
    /// page) now get the full dock; new sites use sheetDock().
    func sheetMiniPlayer() -> some View { modifier(SheetDock()) }
}

/// Bundle 185 (Excel Dec 26): DOCKED tab bar -- full width, no
/// side/bottom floating gaps, square corners, background running
/// through the bottom safe area to the physical edge (the safe
/// inset is padding INSIDE the bar: 56pt of bar above the safe
/// area, 90pt physical with the 34pt home-indicator inset).
/// Solid page black #121212 in both appearances (bundle 186). The moving selection bubble/lens stays GONE
/// (removed earlier in 185): selected is a filled icon + white
/// bold label, unselected an outline icon + grey label, nothing
/// slides between tabs. The mini player floats 8pt above it.
struct CustomTabBar: View {
    /// Sheet dock: tab tap dismisses the sheet, then switches.
    /// Nil on the root dock (switch in place).
    var onSelect: ((Navigation.Tab) -> Void)? = nil
    @State private var nav = Navigation.shared
    @State private var gate = SocialGate.shared
    @State private var badges = MessageBadges.shared

    var body: some View {
        row
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity)
            .frame(height: Theme.dockTabHeight)
            .background {
                // Docked fill: extends through the safe area to
                // the physical bottom edge, full width, square.
                // Bundle 186 (Excel Dec 27: tab bar not black):
                // solid page black #121212 in Glass and Classic
                // alike -- was ultraThinMaterial + #1a1a1a@0.78
                // (Glass) / solid #1a1a1a (Classic), a grey lift
                // over the #121212 page. Spotify-closer: bar =
                // page, selected = filled icon + white label, no
                // pill. Mini player above keeps barGlass tint.
                Rectangle().fill(Theme.bg)
                .ignoresSafeArea(edges: .bottom)
                // Claim taps in the safe-area strip too, so they
                // cannot fall through to the list underneath.
                .contentShape(Rectangle())
                .onTapGesture {}
            }
            .overlay(alignment: .top) {
                Rectangle().fill(Theme.hairline).frame(height: 0.5)
            }
    }

    private var row: some View {
        HStack(spacing: 2) {
            tab(.home, "Home", filled: .home, outline: .home_outline)
            tab(.discover, "Discover", filled: .compass, outline: .compass_outline)
            tab(.search, "Search", filled: .search, outline: .search)
            tab(.library, "Library", filled: .library, outline: .library_outline)
            // Inbox joins the bar only once revealed: followed someone
            // new, or received a first incoming message. Hidden before.
            if gate.revealed {
                tab(.inbox, "Messages", filled: .chatbubble_outline, outline: .chatbubble_outline)
            }
            tab(.you, "You", filled: .person, outline: .person_outline)
        }
    }

    private func tab(_ tab: Navigation.Tab, _ label: String, filled: WebIconName, outline: WebIconName) -> some View {
        let active = nav.tab == tab
        return Button {
            Haptics.light()
            // Bundle189: the dock is stationed over Circle/Blend/
            // DJ/drawer overlays, so a tab tap first closes the
            // overlay -- even a same-tab tap, which returns to
            // that tab's page instead of doing nothing.
            nav.showCircle = false
            nav.showBlend = false
            nav.showDJ = false
            nav.showProfileDrawer = false
            if let onSelect {
                onSelect(tab)
                return
            }
            if active, tab == .search {
                // Already on Search: pop back to the Search page itself.
                nav.searchPath = NavigationPath()
            }
            if !active {
                nav.tab = tab
            }
        } label: {
            VStack(spacing: 3) {
                WebIcon(name: active ? filled : outline, size: 24)
                    .overlay(alignment: .topTrailing) {
                        // Unread bubble on Inbox only: white bubble, black number (B/W accent),
                        // 99+ cap, hidden at zero.
                        if tab == .inbox, badges.totalBadge > 0 {
                            Text(badges.badgeText)
                                .font(.themis(10, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .frame(minWidth: 18)
                                .background(Color.white, in: Capsule())
                                .offset(x: 11, y: -6)
                                .accessibilityIdentifier("inbox-unread-badge")
                        }
                    }
                Text(label)
                    .font(.themis(11.5,
                                  weight: active ? .bold : .medium))
            }
            .foregroundStyle(active ? Color.white : Theme.faint)
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(PlainHit())
        .accessibilityIdentifier("tab-\(label.lowercased())")
        .accessibilityValue(tab == .inbox && badges.totalBadge > 0
                            ? "\(badges.totalBadge) notifications" : "")
    }
}
