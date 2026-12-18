import SwiftUI
import Observation

/// The social reveal gate. The Inbox tab stays hidden until ONLY one
/// of: the user follows someone new, or receives their first incoming
/// message. Sending a message / co-sign / rec never reveals it. The
/// server latches the flag
/// (`social_revealed` in /social/me) so once revealed it never hides
/// again, unfollow included; this mirrors that latch locally.
///
/// UITest overrides: -THEMIS_FORCE_SOCIAL_HIDDEN / -THEMIS_FORCE_SOCIAL_SHOWN
/// pin the gate for before/after screenshots regardless of account state.
@MainActor
@Observable
final class SocialGate {
    static let shared = SocialGate()

    private(set) var revealed = false
    /// Last good handle, persisted with the gate: profile showed the
    /// account email as @handle and Inbox stayed hidden on every cold
    /// launch until /social/me landed (server already said revealed).
    private(set) var cachedHandle: String?

    private static let cacheKey = "cachedSocialGate.v1"
    private struct Cache: Codable { let username: String; let revealed: Bool; let handle: String }

    private var override: Bool? {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-THEMIS_FORCE_SOCIAL_HIDDEN") { return false }
        if args.contains("-THEMIS_FORCE_SOCIAL_SHOWN") { return true }
        return nil
    }

    private init() {
        if let override { revealed = override; return }
        // Seed from last good /social/me for THIS account only, so a
        // revealed inbox + real handle show at first paint; refresh()
        // still overwrites with server truth (and can hide again).
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey),
           let cache = try? JSONDecoder().decode(Cache.self, from: data),
           cache.username == Session.shared.me?.username {
            revealed = cache.revealed
            cachedHandle = cache.handle.isEmpty ? nil : cache.handle
        }
    }

    static func clearCache() {
        UserDefaults.standard.removeObject(forKey: cacheKey)
        shared.revealed = false
        shared.cachedHandle = nil
    }

    /// Fetch /social/me and latch the result. Called on launch, on tab
    /// change and when the profile appears.
    func refresh() async {
        if let override { revealed = override; return }
        guard let me = try? await API.shared.socialMe() else { return }
        apply(me)
    }

    /// Latch from an already-fetched profile (the profile page loads
    /// /social/me itself; no second request needed).
    func apply(_ profile: SocialProfile?) {
        if let override { revealed = override; return }
        guard let profile else { return }
        // Server is truth, never a local latch: a false from the
        // server hides Inbox again (wrong legacy reveal, empty
        // followers/following). No followingCount fallback — that
        // count includes followed artists, who do not reveal.
        revealed = profile.socialRevealed ?? false
        if !profile.handle.isEmpty { cachedHandle = profile.handle }
        if let username = Session.shared.me?.username {
            let cache = Cache(username: username, revealed: revealed,
                              handle: cachedHandle ?? "")
            if let data = try? JSONEncoder().encode(cache) {
                UserDefaults.standard.set(data, forKey: Self.cacheKey)
            }
        }
    }

    /// A follow just succeeded: reveal at once instead of waiting for
    /// the next refresh. (Incoming-message reveal arrives via refresh.)
    func noteFollowed() {
        if override == nil { revealed = true }
    }

    /// Handle safe to display: cached/server handle, else the local
    /// part of an email username — never the full email address.
    static func displayHandle(social: String?, username: String?) -> String? {
        if let social, !social.isEmpty, !social.contains("@") { return social }
        if let cached = shared.cachedHandle, !cached.contains("@") { return cached }
        guard let username, !username.isEmpty else { return nil }
        let local = username.split(separator: "@").first.map(String.init) ?? username
        let clean = local.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        return clean.isEmpty ? nil : clean
    }
}
