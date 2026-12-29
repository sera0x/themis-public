import SwiftUI
import Observation
import UIKit

/// One place for what the floating top bar shows, so the tabs and the bar
/// never disagree about the current tab or the search text.
@Observable
final class Navigation {
    static let shared = Navigation()

    enum Tab: Hashable { case home, discover, search, library, inbox, you }

    var tab: Tab = .home
    var query = ""
    /// The Search tab's navigation path. The search field only shows on the
    /// Search page itself (the root); once an artist or album page is pushed
    /// on top of it, the field hides.
    var searchPath = NavigationPath()
    /// The Home tab's pushed detail pages (a Mix, a shelf). HomeView binds
    /// its NavigationStack to this, so the top bar knows when a detail is
    /// open and can show a back button instead of the settings gear.
    var homePath: [String] = []
    var showSettings = false
    /// Bundle 187: avatar tap opens the side drawer (profile /
    /// recents / updates / settings), Spotify function, THEMIS look.
    var showProfileDrawer = false
    var showRecents = false
    var showDJ = false
    /// Bundle 178: Circle room screen + Blend page, presented
    /// as MainTabs overlays exactly like DJ was. `blendId`
    /// nil with showBlend true is the invite hub.
    var showCircle = false
    var showBlend = false
    var blendId: String?
    /// Bundle 183: the full player is covering Discover.
    /// Covering stops the preview and closing back onto
    /// Discover restarts the settled page's; the view never
    /// disappeared under the overlay, so onAppear/onDisappear
    /// alone can do neither.
    var discoverCovered = false
    /// Build 163 (Excel): the fullscreen-player DJ pill is NOT
    /// always-on. It appears only after DJ has been used this
    /// app session (home DJ card -> DJ talks -> DJ screen
    /// closed) and then stays for the rest of the session.
    /// In-memory only: a relaunch starts with no pill again.
    var djUsedThisSession = false
    /// Set by a tapped share/follower banner: Profile pushes the
    /// Notifications screen on arrival.
    var showNotifications = false
    /// Bumped when settings closes, so Library picks up imports and likes.
    var libraryVersion = 0
    /// (Build 104) libraryPushed, a Bool only PlaylistView set,
    /// is gone: every pushed detail signals detailDepth through
    /// pushedDetailChrome() below, so a page pushed from ANY tab
    /// (Library artist, Profile Recs/Taste match, ...) hides the
    /// floating chrome the same way. The Bool also reset when a
    /// playlist was covered by the next push, letting the scrim
    /// and avatar bleed back over that page's back button.
    /// A chat thread is pushed (from the inbox rows or a profile's
    /// Message button). Set by the thread itself:
    /// the floating top/search bar, tab pill and mini player all hide,
    /// the composer owns the bottom, and the keyboard safe area applies
    /// again so the composer rides above the keyboard. A depth count,
    /// not a Bool: pushing the profile from inside a thread fires the
    /// thread's onDisappear, and a Bool reset there let the search bar
    /// and mini player bleed back over the next chat.
    var chatDepth = 0
    var chatPushed: Bool { chatDepth > 0 }
    func chatAppeared() { chatDepth += 1 }
    func chatDisappeared() { chatDepth = max(0, chatDepth - 1) }
    /// A profile / followers-following list is pushed. Those pushes are
    /// value-less NavigationLinks, so no tab path ever records them:
    /// the floating top bar stayed over the profile (avatar, and on
    /// some routes its glass back circle beside the system back --
    /// the double back button). Depth count, like chatDepth, because
    /// profile -> list -> profile stacks.
    var detailDepth = 0
    var detailPushed: Bool { detailDepth > 0 }
    func detailAppeared() { detailDepth += 1 }
    func detailDisappeared() { detailDepth = max(0, detailDepth - 1) }
    /// True when the current tab has a page pushed on top of it, so the
    /// floating top bar's gear would sit on the navigation back button.
    var isPushed: Bool {
        // A thread can be pushed from ANY tab (Search people ->
        // profile -> Message). The per-tab checks below missed the
        // Search route entirely -- a value-less NavigationLink push
        // never lands in searchPath -- so the floating search field
        // and Cancel stayed on top of the chat.
        if chatPushed || detailPushed { return true }
        switch tab {
        case .home: return !homePath.isEmpty
        case .search: return !searchPath.isEmpty
        // Library / Inbox / You pushes are value-less links: they
        // signal through detailDepth (pushedDetailChrome), which
        // is checked above for every tab.
        case .library, .inbox, .you, .discover: return false
        }
    }

}

/// The web player's fixed glass pill, rebuilt for the phone: settings on the
/// left, the global search in the middle, sync state and the profile on the
/// right. It floats over the page instead of taking a full navigation bar,
/// which is what the web does and what keeps the screen tall.
struct GlassTopBar: View {
    @State private var nav = Navigation.shared
    @State private var actions = ActionCenter.shared
    @State private var session = Session.shared
    @FocusState private var searchFocused: Bool

    // The web's top nav at phone width is a plain row, not a capsule:
    // the search field only on the Search page itself — not on an artist or
    // album page opened from the search results — the avatar on the right,
    // and the settings gear on the Home tab alone. The gear used to float
    // over every tab, where on a pushed page it sat right on the navigation
    // back button. The gradient scrim behind it is TopScrim.
    var body: some View {
        HStack(spacing: 8) {
            if nav.tab == .search && nav.searchPath.isEmpty && ActionCenter.shared.artist == nil {
                searchField
            } else if nav.isPushed {
                // Pushed page: NO floating back here. The page's own
                // navigation bar carries the one back button; a second
                // glass circle beside it was the double back on
                // profile/chat. (MainTabs removes this bar entirely
                // while pushed -- opacity 0 never hid the glass.)
                Spacer(minLength: 0)
            } else if nav.tab == .home {
                // Bundle185 (Excel Dec 26): Home carries its own
                // top row (avatar + All/Music/Blend/Circle chips)
                // in the scroll content; no floating gear/avatar
                // duplicate. Bundle 187: that row carries its own
                // plain gear -> Settings (avatar -> You alone
                // left Settings unreachable).
                Spacer(minLength: 0)
            } else {
                // No settings gear here: it lives on Home alone.
                Spacer(minLength: 0)
            }

            // Cancel has to exist while the SEARCH is in use, not only while
            // the field holds focus. Scrolling the results drops the keyboard
            // (SearchView's interactive dismissal), focus goes false, and the
            // old `if searchFocused` deleted this button the moment the
            // finger was on its way to it -- the touch then fell through to
            // the page underneath, which is exactly "Cancel doesn't tap".
            // It now stays while there is a query to cancel, and it owns a
            // full 44pt target instead of the bare 15pt glyph it used to be.
            if nav.tab == .search && (searchFocused || !nav.query.isEmpty) {
                Button {
                    nav.query = ""
                    searchFocused = false
                    hideKeyboard()
                } label: {
                    Text("Cancel")
                        .font(.themis(15))
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
                .accessibilityLabel("Cancel search")
            } else if nav.tab == .home {
                // Home top row owns the avatar (see HomeView).
                Spacer(minLength: 0)
            } else {
                // The avatar goes to your profile. It used to open
                // Settings -- the same action as the gear beside
                // it, two icons doing one job.
                Button {
                    searchFocused = false
                    nav.showProfileDrawer = true
                } label: {
                    avatar
                }
                .buttonStyle(PlainHit())
                .accessibilityLabel("Profile menu")
            }
        }
        .padding(.horizontal, 14)
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            WebIcon(name: .search_outline, size: 20)
                .foregroundStyle(Theme.dim)
            TextField("Artists, Songs, Lyrics, and...", text: $nav.query)
                .focused($searchFocused)
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") { searchFocused = false }
                    }
                }
                .onChange(of: actions.artist) { _, new in if new != nil { searchFocused = false } }
                .onChange(of: nav.searchPath) { _, _ in searchFocused = false }
                .font(.themis(14))
                .foregroundStyle(Theme.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onChange(of: nav.query) { _, _ in
                    if nav.tab != .search { nav.tab = .search }
                }
                .onSubmit {
                    if nav.tab != .search { nav.tab = .search }
                    searchFocused = false
                }
            if !nav.query.isEmpty {
                Button {
                    nav.query = ""
                    searchFocused = false
                    hideKeyboard()
                } label: {
                    WebIcon(name: .close_circle_outline, size: 20)
                        .foregroundStyle(Theme.dim)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 36)
        // Build 162: field radius 12, not a full pill (audit).
        // One magnifier only -- iOS never had the duplicate
        // white-circle search button Android had.
        // Bundle 185 (Excel: "Search bar isnt glass?"): the
        // field follows Appearance via fieldGlass -- Glass is
        // #1a1a1a 0.62 under clear glass / material, Classic
        // flat #242424. It no longer shares the bottom bars'
        // solid fill.
        .fieldGlass(RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous))
        .modifier(PrismWarpGlass(shape: RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous), wash: false))
        .contentShape(RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous))
        .onTapGesture {
            nav.tab = .search
            searchFocused = true
        }
    }

    private var avatar: some View {
        AvatarCircle(picture: session.me?.picture,
                     initial: String((session.me?.displayName ?? "?").prefix(1)).uppercased())
    }

    private var initial: some View {
        Text(String((session.me?.displayName ?? "?").prefix(1)).uppercased())
            .font(.themis(13, weight: .bold))
            .foregroundStyle(Theme.text)
    }
}

/// The profile picture, cached on the device. AsyncImage is why the avatar
/// came and went: it has no cache, so every rebuild of the top bar started a
/// fresh download and painted the initial inside the circle until the bytes
/// landed -- a slow or failed request left the initial there, and a hidden,
/// re-shown or tab-switched bar started the dance again. ImageStore is the
/// app's own memory+disk cache, and a failed refresh now leaves the last good
/// picture in place instead of blanking it.
struct AvatarCircle: View {
    let picture: String?
    let initial: String
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Circle().fill(Color(red: 0x23 / 255, green: 0x23 / 255, blue: 0x26 / 255))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Text(initial)
                    .font(.themis(13, weight: .bold))
                    .foregroundStyle(Theme.text)
            }
        }
        .frame(width: 34, height: 34)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.1), lineWidth: 1))
        .task(id: picture) {
            guard let picture, !picture.isEmpty, let url = API.mediaURL(picture) else { return }
            if let cached = ImageStore.shared.cachedImage(for: url) { image = cached }
            if let loaded = await ImageStore.shared.image(for: url) { image = loaded }
        }
    }
}

/// The scrim behind the bar: page content dims out under the status bar
/// instead of running through the search text.
struct TopScrim: View {
    var body: some View {
        LinearGradient(
            colors: [Theme.bg, Theme.bg.opacity(0.94), Theme.bg.opacity(0.72), Theme.bg.opacity(0)],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 118)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
    }
}


extension View {
    /// The one treatment for every pushed detail page (build
    /// 104). Root cause of the dim profile back button + avatar
    /// bleed: only OtherProfile/SocialList signalled
    /// detailDepth, so pages pushed from Profile (Recs, Taste
    /// match) and Library (artist) never told MainTabs a detail
    /// was open -- TopScrim stayed over the navigation bar,
    /// dimming the system back button to almost nothing, and
    /// GlassTopBar's avatar floated over the page. Per-page
    /// onAppear signalling is how that class kept recurring, so
    /// it lives here once:
    /// - appear/disappear drive detailDepth (depth, not Bool:
    ///   profile -> list -> profile stacks, and a covered page's
    ///   onDisappear must not un-hide the chrome);
    /// - the navigation bar gets a real background, so scrolled
    ///   content (the profile avatar, artwork) cannot bleed
    ///   under the back button and wash it out. Hero pages whose
    ///   art runs full-bleed under the bar (artist, release,
    ///   playlist) pass barBackground: false and keep their
    ///   hidden bar -- they still signal, which is the part
    ///   that was missing.
    func pushedDetailChrome(barBackground: Bool = true) -> some View {
        self
            .onAppear { Navigation.shared.detailAppeared() }
            .onDisappear { Navigation.shared.detailDisappeared() }
            // No toolbarBackground at all: forcing bar background
            // visibility on pushes rendered a second back circle
            // above the bar (b124 chat, b127-129 everywhere).
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

/// Bundle 187 profile drawer: avatar tap slides this in from the
/// left over a dimmed page. View profile / Recents / Updates /
/// Settings and privacy -- every row is a real destination.
/// No "Add account": multi-account does not exist yet, a dead
/// row would be a lie.
/// Bundle201 (Excel): less Spotify-like, THEMIS's own look --
/// opaque black body, a Mesh Bloom gradient band behind the
/// avatar/name fading into the black, T H E M I S wordmark,
/// hairline rows. Readable and opaque throughout (no glass).
struct ProfileDrawerView: View {
    @State private var nav = Navigation.shared
    @State private var session = Session.shared
    @State private var badges = MessageBadges.shared
    /// Bundle203: the drawer's band takes the CURRENT SONG's
    /// cover colour. No song / no colour yet = black/grey/white
    /// fallback (never a random hue).
    @State private var player = Player.shared
    @State private var songColor: Color?

    private var name: String { session.me?.displayName ?? session.me?.username ?? "Listener" }

    var body: some View {
        ZStack(alignment: .leading) {
            Color.black.opacity(0.72).ignoresSafeArea()
                .onTapGesture { nav.showProfileDrawer = false }
            VStack(alignment: .leading, spacing: 0) {
                Text("T H E M I S")
                    .font(.themis(12, weight: .bold))
                    .tracking(2)
                    .foregroundStyle(Color.white.opacity(0.85))
                    .padding(.bottom, 18)
                Button {
                    nav.showProfileDrawer = false
                    nav.tab = .you
                } label: {
                    HStack(spacing: 14) {
                        AvatarCircle(picture: session.me?.picture,
                                     initial: String(name.prefix(1)).uppercased())
                            .scaleEffect(1.8)
                            .frame(width: 62, height: 62)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).font(.themis(20, weight: .bold))
                                .foregroundStyle(Theme.text).lineLimit(1)
                            Text("View profile").font(.themis(13.5))
                                .foregroundStyle(Theme.dim)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
                .accessibilityIdentifier("drawer-view-profile")
                Divider().overlay(Theme.hairline).padding(.vertical, 18)
                row("clock.arrow.circlepath", "Recents", "Listening history", "drawer-recents") {
                    nav.showProfileDrawer = false
                    nav.tab = .you
                    nav.showRecents = true
                }
                row("bell", "Updates", "Notifications", "drawer-updates",
                    badge: badges.totalBadge > 0 ? badges.badgeText : nil) {
                    nav.showProfileDrawer = false
                    nav.tab = .you
                    nav.showNotifications = true
                }
                row("slider.horizontal.3", "Settings and privacy", nil, "drawer-settings") {
                    nav.showProfileDrawer = false
                    nav.showSettings = true
                }
                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.top, 64)
            .padding(.bottom, 28)
            .frame(width: min(UIScreen.main.bounds.width * 0.82, 340))
            .frame(maxHeight: .infinity, alignment: .top)
            .background(alignment: .top) {
                // Opaque black, Mesh Bloom band at the top
                // fading down into it -- the gradient is the
                // accent, the rows sit on plain black.
                ZStack(alignment: .top) {
                    Color.black
                    // Bundle203: song-colour band fading into the
                    // black body; monochrome black/grey/white
                    // when nothing is playing or art has no
                    // colour. Same 300pt band, same fade.
                    LinearGradient(
                        colors: songColor.map {
                            [$0.opacity(0.85), $0.opacity(0.35), .black]
                        } ?? [Color.white.opacity(0.28),
                              Color.gray.opacity(0.35), .black],
                        startPoint: .top, endPoint: .bottom)
                        .frame(height: 300)
                        .frame(maxWidth: .infinity)
                        .animation(.easeInOut(duration: 0.35), value: songColor)
                }
            }
            .overlay(alignment: .trailing) {
                Rectangle().fill(Theme.hairline).frame(width: 0.5)
            }
            .ignoresSafeArea(edges: .vertical)
        }
        .task(id: player.current?.id) {
            songColor = nil
            guard let track = player.current,
                  let image = await ImageStore.shared.firstImage(
                    candidates: [track.artURL(size: 240)]
                        + track.artFallbacks),
                  !Task.isCancelled,
                  player.current?.id == track.id else { return }
            songColor = image.deepTintColor ?? image.averageColor
        }
    }

    private func row(_ icon: String, _ title: String, _ sub: String?,
                     _ id: String, badge: String? = nil,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: icon)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.themis(17, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    if let sub {
                        Text(sub).font(.themis(12.5)).foregroundStyle(Theme.dim)
                    }
                }
                Spacer(minLength: 0)
                if let badge {
                    Text(badge).font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 6).frame(minHeight: 18)
                        .background(Color.white, in: Capsule())
                }
            }
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainHit())
        .accessibilityIdentifier(id)
    }
}
