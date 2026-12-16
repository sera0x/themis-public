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

    private var override: Bool? {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-THEMIS_FORCE_SOCIAL_HIDDEN") { return false }
        if args.contains("-THEMIS_FORCE_SOCIAL_SHOWN") { return true }
        return nil
    }

    private init() {
        if let override { revealed = override }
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
    }

    /// A follow just succeeded: reveal at once instead of waiting for
    /// the next refresh. (Incoming-message reveal arrives via refresh.)
    func noteFollowed() {
        if override == nil { revealed = true }
    }
}
