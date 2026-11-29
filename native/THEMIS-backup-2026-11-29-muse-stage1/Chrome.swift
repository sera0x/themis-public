import SwiftUI
import Observation

/// One place for what the floating top bar shows, so the tabs and the bar
/// never disagree about the current tab or the search text.
@Observable
final class Navigation {
    static let shared = Navigation()

    enum Tab: Hashable { case home, search, library }

    var tab: Tab = .home
    var query = ""
    var showSettings = false
    /// Bumped when settings closes, so Library picks up imports and likes.
    var libraryVersion = 0
}

/// The web player's fixed glass pill, rebuilt for the phone: settings on the
/// left, the global search in the middle, sync state and the profile on the
/// right. It floats over the page instead of taking a full navigation bar,
/// which is what the web does and what keeps the screen tall.
struct GlassTopBar: View {
    @State private var nav = Navigation.shared
    @State private var session = Session.shared
    @FocusState private var searchFocused: Bool
    @State private var breathe = false

    var body: some View {
        HStack(spacing: 6) {
            Button {
                searchFocused = false
                nav.showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 15.5, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")

            searchField

            Button {
                nav.showSettings = true
            } label: {
                avatar
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Your profile")
        }
        .padding(.leading, 7)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        .background {
            ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(Theme.bg.opacity(0.42))
            }
        }
        .overlay(
            Capsule().stroke(Color.white.opacity(Theme.glass ? 0.14 : 0.08), lineWidth: 1)
        )
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.42), radius: 22, y: 10)
        .padding(.horizontal, 12)
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Theme.dim)
            TextField("Search songs, artists, albums", text: $nav.query)
                .focused($searchFocused)
                .font(.system(size: 13.5))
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
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.dim)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
            // The web puts a small breathing dot next to the avatar; it reads
            // as "this account is in sync" without spending a word on it.
            Circle()
                .fill(Theme.accent)
                .frame(width: 5, height: 5)
                .opacity(breathe ? 0.45 : 1)
                .scaleEffect(breathe ? 1.35 : 1)
                .padding(.leading, 1)
                .onAppear {
                    withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                        breathe = true
                    }
                }
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 11)
        .frame(height: 34)
        .background(Capsule().fill(Color.white.opacity(0.06)))
        .contentShape(Capsule())
        .onTapGesture {
            nav.tab = .search
            searchFocused = true
        }
    }

    private var avatar: some View {
        ZStack {
            Circle().fill(Theme.surfaceHi)
            if let picture = session.me?.picture, let url = URL(string: picture), !picture.isEmpty {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    initial
                }
            } else {
                initial
            }
        }
        .frame(width: 30, height: 30)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.16), lineWidth: 1))
    }

    private var initial: some View {
        Text(String((session.me?.displayName ?? "?").prefix(1)).uppercased())
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.text)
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
