import Foundation
import MediaPlayer
import UIKit

/// Diagnostics for iOS 26 animated lock-screen artwork (1.17de).
///
/// What the system actually does with the animated artwork objects is
/// invisible: Player sets the 1x1 and 3x4 keys and the system may or may
/// not ask for the preview image or the video file. These counters say
/// what happened, so a lock screen that stays still can be told apart
/// from one that never got an object at all:
///   - set:     the key was set in the now-playing info (make() called)
///   - preview: the system asked for the preview image
///   - video:   the system asked for the video file
/// ...each per shape (square 1:1 / tall 3:4). The handlers run on
/// whatever thread the system calls them on, so the counters are
/// lock-guarded. `summary` is shown in Settings -> Animated artwork.
/// Only make() needs iOS 26 (it builds the animated object); the
/// counters and summary are plain values and readable anywhere.
enum AnimatedArtDiag {
    private static let lock = NSLock()
    private static var squareSet = 0
    private static var squarePreview = 0
    private static var squareVideo = 0
    private static var tallSet = 0
    private static var tallPreview = 0
    private static var tallVideo = 0

    /// Why the last track did or did not get animated art. The set /
    /// preview / video counters above stay silent when a load never
    /// starts (a Low Data switch, the toggle off, no cover): the
    /// status names the blocker so Settings can say which switch to
    /// flip instead of showing zeros with no explanation.
    private static var lastStatus = "Not tried yet — play a track with an animated cover."

    /// Build an animated artwork object, counting the set and every
    /// preview/video handler call the system makes on it. Use this for
    /// every 1x1 / 3x4 animated artwork object instead of constructing
    /// MPMediaItemAnimatedArtwork directly. Scoped withLock (not
    /// lock/unlock): the handlers run in async contexts, where the
    /// manual pair warns.
    @available(iOS 26.0, *)
    static func make(id: String, tall: Bool, preview: UIImage, url: URL) -> MPMediaItemAnimatedArtwork {
        lock.withLock { if tall { tallSet += 1 } else { squareSet += 1 } }
        return MPMediaItemAnimatedArtwork(
            artworkID: id,
            previewImageRequestHandler: { _ in
                lock.withLock { if tall { tallPreview += 1 } else { squarePreview += 1 } }
                return preview
            },
            videoAssetFileURLRequestHandler: { _ in
                lock.withLock { if tall { tallVideo += 1 } else { squareVideo += 1 } }
                return url
            }
        )
    }

    /// Record why the current track did or did not get animated art
    /// (callers: Player.loadAnimatedArtwork). Shown as the second
    /// line of `summary`.
    static func note(_ text: String) {
        lock.withLock { lastStatus = text }
    }

    /// One line for Settings -> Animated artwork, e.g.
    /// "Square set 3 · preview 2 · video 1 — Tall set 3 · preview 1 · video 0".
    /// A set count with a zero video count means the system took the
    /// object but never asked for the video; a zero set count means no
    /// animated artwork was ever offered for the tracks played.
    static var summary: String {
        lock.withLock {
            "Square set \(squareSet) · preview \(squarePreview) · video \(squareVideo) — Tall set \(tallSet) · preview \(tallPreview) · video \(tallVideo)\n\(lastStatus)"
        }
    }
}
