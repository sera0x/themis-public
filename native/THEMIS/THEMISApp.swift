import SwiftUI
import Observation
import MediaPlayer
import WidgetKit
import UIKit

@main
struct THEMISApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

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

    // Last good /me, persisted so a slow/offline launch shows the
    // real profile instead of blank "Listener" while restore runs.
    // Cleared on sign-out and on a real 401 -- never resurrects a
    // dead session, it only covers transport failures.
    private static let cacheKey = "cachedMe.v1"

    init() {
        if API.sessionToken() != nil,
           let data = UserDefaults.standard.data(forKey: Self.cacheKey) {
            me = try? JSONDecoder().decode(Me.self, from: data)
        }
    }

    private func setMe(_ fresh: Me?) {
        me = fresh
        // Server says onboarded (done on web, or a previous install):
        // persist the per-account local flag so a later /me hiccup
        // reporting false can never resurrect the picker.
        if let fresh, fresh.onboarded {
            OnboardingStore.setDone(true, for: fresh.username)
        }
        if let fresh, let data = try? JSONEncoder().encode(fresh) {
            UserDefaults.standard.set(data, forKey: Self.cacheKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.cacheKey)
        }
    }

    private func sessionDied() {
        API.clearSession()
        setMe(nil)
        // Build215: expired/revoked session is a sign-out --
        // clear the lockscreen session so animated wallpaper
        // art does not persist (signOut already did this).
        Player.shared.clearNowPlayingSession()
    }

    func restore() async {
        checking = true
        defer { checking = false }
        guard let token = API.sessionToken() else { setMe(nil); return }
        // Re-home the cookie under the current host in case it was
        // minted under an older one (see API.perform).
        API.adoptSession(token: token)
        do {
            setMe(try await API.shared.me())
        } catch APIError.unauthorized {
            // Expired / revoked / legacy-format token: the server has
            // signed this device out. Clear it so RootView shows the
            // login screen instead of a signed-in-looking shell with
            // a blank profile and every request 401ing.
            sessionDied()
        } catch {
            // Offline or a slow server must not log the user out: keep the
            // token and the cached profile, tabs load from cache.
        }
    }

    func signIn(username: String, password: String) async {
        error = nil
        signingIn = true
        defer { signingIn = false }
        do {
            try await API.shared.login(username: username, password: password)
            setMe(try await API.shared.me())
        } catch APIError.unauthorized {
            error = "Wrong username or password."
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The web's default way in: a six-digit code sent to the address.
    /// purpose is "login" or "signup" (the web's Sign in / Create account
    /// tabs); a fresh signup lands with onboarded == false, which is what
    /// shows the artist picker in RootView.
    func signIn(email: String, code: String, purpose: String = "login") async {
        error = nil
        signingIn = true
        defer { signingIn = false }
        do {
            _ = try await API.shared.verifyEmailCode(email: email, code: code, purpose: purpose)
            setMe(try await API.shared.me())
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The web's "Forgot password?" flow: a code by email, then a new
    /// password — POST /auth/email/verify with purpose "reset". A successful
    /// reset signs the account in, same as the web redirect to /player.
    func resetPassword(email: String, code: String, password: String) async {
        error = nil
        signingIn = true
        defer { signingIn = false }
        do {
            _ = try await API.shared.verifyEmailCode(email: email, code: code,
                                                     purpose: "reset", password: password)
            setMe(try await API.shared.me())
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
            setMe(try await API.shared.me())
        } catch {
            sessionDied()
            self.error = "Google sign-in did not finish. Try again."
        }
    }

    func refreshMe() async {
        do {
            setMe(try await API.shared.me())
        } catch APIError.unauthorized {
            sessionDied()
        } catch {
            // Transient: keep the profile we have.
        }
    }

    func signOut() {
        API.shared.logout()
        SocialGate.clearCache()
        setMe(nil)
        // Lane D: nil alone was resurrected by the next tick /
        // artwork publish (stored animated art re-applied), so
        // the wallpaper survived sign-out. Clear through the
        // player, which latches the session cleared.
        Player.shared.clearNowPlayingSession()
        WidgetCenter.shared.reloadAllTimelines()
    }
}

struct RootView: View {
    @State private var session = Session.shared
    @State private var updateChecker = UpdateChecker.shared
    @State private var openingDone = OpeningAnimationView.shouldSkip

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            if ProcessInfo.processInfo.arguments.contains("-THEMIS_SEED_MINIPLAYER_LOADING") {
                // CI screenshot proof only (set by the UI test,
                // never in normal use): miniplayer with a track
                // loading/buffering -- transport must show the
                // pause icon, not wave bars (build 166).
                SeedMiniplayerLoadingView()
            } else if ProcessInfo.processInfo.arguments.contains("-THEMIS_SEED_LIKED_ORDER") {
                // CI screenshot proof only (set by the UI test, never
                // in normal use): Liked Songs with canned tracks in
                // server order (oldest liked first), proving the
                // page displays newest first and the search field's
                // shorter size. Titles say "seed" on purpose.
                NavigationStack {
                    PlaylistView(
                        playlistId: "seed-liked",
                        fallbackName: "Liked Songs",
                        isLiked: true,
                        seedTracks: [
                            Track(id: "seed-liked-1", videoId: "seed-liked-1",
                                  title: "1 · Oldest liked (seed)",
                                  artist: "Seed proof", durationMs: 181_000),
                            Track(id: "seed-liked-2", videoId: "seed-liked-2",
                                  title: "2 · Liked second (seed)",
                                  artist: "Seed proof", durationMs: 192_000),
                            Track(id: "seed-liked-3", videoId: "seed-liked-3",
                                  title: "3 · Liked third (seed)",
                                  artist: "Seed proof", durationMs: 203_000),
                            Track(id: "seed-liked-4", videoId: "seed-liked-4",
                                  title: "4 · Newest liked (seed)",
                                  artist: "Seed proof", durationMs: 214_000),
                        ])
                }
            } else if ProcessInfo.processInfo.arguments.contains("-THEMIS_FORCE_ONBOARDING") {
                // CI screenshot proof only (set by the UI test, never in
                // normal use): the fresh-account picker without needing
                // a fresh account on the runner.
                OnboardingView()
            } else if session.signedIn || API.sessionToken() != nil {
                // A saved token means the tabs open at once; /me refreshes
                // in the background instead of holding the launch screen.
                // A new account (onboarded == false) picks 2–3 seed artists
                // first, so Home opens with music, not an empty screen.
                // Existing accounts never see the picker again.
                if let me = session.me, !me.onboarded, !OnboardingStore.done(for: me.username) {
                    OnboardingView()
                } else {
                    MainTabs()
                }
            } else if session.checking {
                // The system launch screen already shows the same mark on the
                // same black plate; this carries it through while the session
                // is restored, so opening the app never flashes a blank page.
                VStack(spacing: 18) {
                    Image("LaunchLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 132, height: 132)
                    Text("THEMIS")
                        .font(.system(size: 17, weight: .semibold))
                        .tracking(4)
                        .foregroundStyle(Theme.text.opacity(0.9))
                    EqBars(color: Theme.accent, height: 11)
                        .padding(.top, 2)
                }
                .transition(.opacity)
            } else {
                LoginView()
            }

            // Opening A (Draw-On waveform): an overlay only. The tabs /
            // login above and the session restore in .task run from the
            // first frame underneath it, so it never blocks loading and
            // never starts playback. Tap skips; it removes itself at
            // ~1.2s. See OpeningAnimation.swift.
            if !openingDone {
                OpeningAnimationView(
                    frozenProgress: OpeningAnimationView.frozenStageProgress
                ) {
                    openingDone = true
                }
                .zIndex(10)
            }
        }
        .task {
            // CI widget proof only: THEMIS_SEED_WIDGET=1 (set by the UI
            // test, never in normal use) seeds a now-playing snapshot
            // for Tems - Me & U (3:12, playing from 0:42) + cover, so
            // the gallery / home-screen widget screenshots show the
            // real song, artist, art and live progress without sign-in
            // or playback. Fallback art first (instant), then the real
            // cover from the iTunes Search API replaces it.
            if ProcessInfo.processInfo.environment["THEMIS_SEED_WIDGET"] == "1" {
                NowPlayingStore.publish(title: "Me & U", artist: "Tems",
                                        album: nil, isPlaying: true,
                                        position: 42, duration: 192)
                let size = CGSize(width: 320, height: 320)
                let art = UIGraphicsImageRenderer(size: size).image { ctx in
                    UIColor(white: 0.12, alpha: 1).setFill()
                    ctx.fill(CGRect(origin: .zero, size: size))
                    UIColor.white.setFill()
                    ctx.cgContext.fillEllipse(in: CGRect(x: 60, y: 60, width: 200, height: 200))
                    UIColor(white: 0.12, alpha: 1).setFill()
                    ctx.cgContext.fillEllipse(in: CGRect(x: 140, y: 140, width: 40, height: 40))
                    let label = "TEMS" as NSString
                    label.draw(at: CGPoint(x: 108, y: 262),
                               withAttributes: [.font: UIFont.boldSystemFont(ofSize: 34),
                                                .foregroundColor: UIColor.white])
                }
                NowPlayingStore.publishArtwork(art)
                WidgetCenter.shared.reloadAllTimelines()
                Task {
                    // Harden the seed against the two races seen in CI:
                    // (1) the player's launch restore republishing its
                    // own track over the seed, (2) the shared keychain
                    // not being readable by the widget in the simulator
                    // (placeholder tile). Re-publish locally AND post to
                    // the server /nowplaying channel (the widget's
                    // sideload-proof fallback) a few times while the
                    // test is still in the app, cover included.
                    // Publish FIRST with fallback art; fetching the
                    // real cover first let the player's restore
                    // publish win and the loop then ran suspended in
                    // the background (placeholder/white widget, CI
                    // fix2/fix3). Cover swaps in when it lands.
                    var cover = art
                    for i in 0..<8 {
                        NowPlayingStore.publishArtwork(cover)
                        NowPlayingStore.publish(title: "Me & U", artist: "Tems",
                                                album: nil, isPlaying: true,
                                                position: 42 + Double(i * 2),
                                                duration: 192)
                        WidgetCenter.shared.reloadAllTimelines()
                        await Self.postSeedToServer(cover: cover,
                                                    position: 42 + Double(i * 2))
                        if i == 0, let real = await Self.fetchTemsCover() {
                            cover = real
                        }
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                    }
                }
            }
            await session.restore()
        }
        .task {
            // Update popup (build 205): launch only, after the
            // opening animation, never blocking and never repeated
            // on foreground. Fails silent offline; Later snoozes
            // 24h. See UpdateCheck.swift.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await UpdateChecker.shared.checkOnLaunch()
        }
        .alert("New version",
               isPresented: Binding(
                   get: { updateChecker.pending != nil },
                   set: { if !$0, let update = updateChecker.pending {
                       updateChecker.snooze(update)
                   } })) {
            if let update = updateChecker.pending {
                Button("Update") { updateChecker.open(update) }
                Button("Later", role: .cancel) { updateChecker.snooze(update) }
            }
        } message: {
            Text(updateChecker.pending?.message ?? "")
        }
    }

    /// CI seed only: post Tems - Me & U to the same /nowplaying
    /// channel the player reports to, keyed by identifierForVendor
    /// (the value the widget extension fetches with).
    static func postSeedToServer(cover: UIImage, position: Double) async {
        guard let deviceId = UIDevice.current.identifierForVendor?.uuidString,
              let url = URL(string: "\(API.base.absoluteString)/nowplaying") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = API.sessionToken() {
            req.setValue("themis_session=\(token)", forHTTPHeaderField: "Cookie")
        }
        req.timeoutInterval = 8
        let artB64 = cover.resized(to: 320).jpegData(compressionQuality: 0.7)?
            .base64EncodedString()
        let body: [String: Any] = [
            "device_id": deviceId, "title": "Me & U", "artist": "Tems",
            "album": NSNull(), "video_id": "", "is_playing": true,
            "position": position, "duration": 192,
            "artwork": NSNull(), "artwork_b64": artB64 as Any,
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        _ = try? await URLSession.shared.data(for: req)
    }

    /// CI seed cover only: Tems - Me & U artwork via the public
    /// iTunes Search API (no hardcoded artwork URL / id). Nil on any
    /// failure -- the drawn fallback art stays.
    static func fetchTemsCover() async -> UIImage? {
        var comps = URLComponents(string: "https://itunes.apple.com/search")
        comps?.queryItems = [URLQueryItem(name: "term", value: "Tems Me & U"),
                             URLQueryItem(name: "entity", value: "song"),
                             URLQueryItem(name: "limit", value: "10")]
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else { return nil }
        let match = results.first {
            ($0["artistName"] as? String) == "Tems"
                && ($0["trackName"] as? String) == "Me & U"
        } ?? results.first { ($0["artistName"] as? String) == "Tems" }
        guard let artStr = match?["artworkUrl100"] as? String else { return nil }
        let big = artStr.replacingOccurrences(of: "100x100bb", with: "600x600bb")
        guard let artURL = URL(string: big),
              let (imgData, _) = try? await URLSession.shared.data(from: artURL) else { return nil }
        return UIImage(data: imgData)
    }
}

/// CI screenshot seed only (-THEMIS_SEED_MINIPLAYER_LOADING):
/// the real MiniPlayer over a plain background with a seeded
/// loading track. Re-seeds briefly so the launch restore
/// cannot overwrite the seed before the shot (same hardening
/// as the widget seed above).
struct SeedMiniplayerLoadingView: View {
    @Namespace private var namespace

    var body: some View {
        VStack {
            Spacer()
            MiniPlayer(namespace: namespace) {}
                .padding(.horizontal, 12)
                .padding(.bottom, 24)
        }
        .task {
            for _ in 0..<8 {
                Player.shared.seedLoadingMiniplayerForScreenshot()
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }
}
