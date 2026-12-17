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
    /// Bumped when settings closes, so Library picks up imports and likes.
    var libraryVersion = 0
    /// A playlist (or other detail) is pushed on top of the Library tab.
    /// Set by the pushed page itself, on appear and disappear.
    var libraryPushed = false
    /// A chat thread is pushed (from the inbox rows or a profile's
    /// Message button). Set by the thread itself, like libraryPushed:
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
    /// True when the current tab has a page pushed on top of it, so the
    /// floating top bar's gear would sit on the navigation back button.
    var isPushed: Bool {
        // A thread can be pushed from ANY tab (Search people ->
        // profile -> Message). The per-tab checks below missed the
        // Search route entirely -- a value-less NavigationLink push
        // never lands in searchPath -- so the floating search field
        // and Cancel stayed on top of the chat.
        if chatPushed { return true }
        switch tab {
        case .home: return !homePath.isEmpty
        case .search: return !searchPath.isEmpty
        case .library: return libraryPushed
        case .inbox, .you: return false
        default: return false
        }
    }

    /// Pop the current tab's pushed page. The top bar's back button calls
    /// this; it is the same height and position as the settings gear, so
    /// every pushed page gets a back button where the gear was.
    func goBack() {
        switch tab {
        case .home:
            if !homePath.isEmpty { homePath.removeLast() }
        case .search:
            if !searchPath.isEmpty { searchPath.removeLast() }
        default:
            break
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
                // A detail page is open: a BACK button, same 44pt circle
                // and same height as the settings gear, in its place.
                // The gear lives on the Home root page alone; it never
                // sits on top of a back button again.
                Button {
                    nav.goBack()
                } label: {
                    WebIcon(name: .chevron_back, size: 24)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .liquidGlass(Circle())
                        .modifier(PrismWarpGlass(shape: Circle(), wash: false))
                        .overlay { if !Theme.glass { Circle().stroke(Color.white.opacity(0.35), lineWidth: 1) } }
                        .contentShape(Circle())
                }
                .buttonStyle(PlainHit())
                .accessibilityLabel("Back")
                Spacer(minLength: 0)
            } else if nav.tab == .home {
                Button {
                    searchFocused = false
                    nav.showSettings = true
                } label: {
                    WebIcon(name: .settings_outline, size: 24)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .liquidGlass(Circle())
                        .modifier(PrismWarpGlass(shape: Circle(), wash: false))
                        .overlay { if !Theme.glass { Circle().stroke(Color.white.opacity(0.35), lineWidth: 1) } }
                        .contentShape(Circle())
                }
                .buttonStyle(PlainHit())
                .accessibilityLabel("Settings")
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
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
                .accessibilityLabel("Cancel search")
            } else {
                Button {
                    nav.showSettings = true
                } label: {
                    avatar
                }
                .buttonStyle(PlainHit())
                .accessibilityLabel("Your profile")
            }
        }
        .padding(.horizontal, 14)
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            WebIcon(name: .search_outline, size: 18)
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
                .font(.system(size: 14))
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
                    WebIcon(name: .close_circle_outline, size: 18)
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
        .barGlass(Capsule())
        .modifier(PrismWarpGlass(shape: Capsule(), wash: false))
        .contentShape(Capsule())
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
            .font(.system(size: 13, weight: .bold))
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
private struct AvatarCircle: View {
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
                    .font(.system(size: 13, weight: .bold))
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
