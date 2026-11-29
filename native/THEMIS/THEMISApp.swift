import SwiftUI
import Observation
import MediaPlayer
import WidgetKit

@main
struct THEMISApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(.white)
        }
    }
}

/// Who is signed in. The native app keeps the same server session the web
/// player uses, so a login here is a login there.
@MainActor
@Observable
final class Session {
    static let shared = Session()

    private(set) var me: Me?
    private(set) var checking = true
    private(set) var signingIn = false
    var error: String?

    var signedIn: Bool { me != nil }
    var userId: String { me?.username ?? "personal" }

    func restore() async {
        checking = true
        defer { checking = false }
        guard API.sessionToken() != nil else { return }
        do {
            me = try await API.shared.me()
        } catch {
            API.clearSession()
            me = nil
        }
    }

    func signIn(username: String, password: String) async {
        error = nil
        signingIn = true
        defer { signingIn = false }
        do {
            try await API.shared.login(username: username, password: password)
            me = try await API.shared.me()
        } catch APIError.unauthorized {
            error = "Wrong username or password."
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The web's default way in: a six-digit code sent to the address.
    func signIn(email: String, code: String) async {
        error = nil
        signingIn = true
        defer { signingIn = false }
        do {
            _ = try await API.shared.verifyEmailCode(email: email, code: code)
            me = try await API.shared.me()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Google finishes in a browser and comes back as themis://auth?t=…
    func completeGoogle(token: String) async {
        error = nil
        signingIn = true
        defer { signingIn = false }
        API.adoptSession(token: token)
        do {
            me = try await API.shared.me()
        } catch {
            API.clearSession()
            me = nil
            self.error = "Google sign-in did not finish. Try again."
        }
    }

    func refreshMe() async {
        if let fresh = try? await API.shared.me() {
            me = fresh
        }
    }

    func signOut() {
        API.shared.logout()
        me = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        NowPlayingStore.clear()
        WidgetCenter.shared.reloadAllTimelines()
    }
}

struct RootView: View {
    @State private var session = Session.shared

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            if session.checking {
                VStack(spacing: 14) {
                    Text("THEMIS")
                        .font(.system(size: 24, weight: .bold))
                        .tracking(1.5)
                        .foregroundStyle(Theme.text)
                    EqBars(color: Theme.accent, height: 14)
                }
                .shimmer()
            } else if session.signedIn {
                MainTabs()
            } else {
                LoginView()
            }
        }
        .task { await session.restore() }
    }
}
