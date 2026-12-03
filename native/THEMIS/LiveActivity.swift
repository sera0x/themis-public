import ActivityKit
import Foundation

/// Starts, updates and ends the Live Activity for what's playing.
/// The app owns it: the widget extension only renders it. Updates are
/// cheap on purpose -- only when the track or play/pause changes, plus
/// at most once per 30s while playing so the progress bar keeps moving
/// without burning the ActivityKit budget. The Lock Screen / Dynamic
/// Island UI computes the live position from `updatedAt`, so the bar
/// keeps moving between updates.
@MainActor
enum LiveActivityManager {
    private static var activity: Activity<ThemisLiveActivityAttributes>?
    private static var lastTitle: String?
    private static var lastIsPlaying: Bool?
    private static var lastUpdate = Date.distantPast

    /// The switch in Settings -> Playback. On by default.
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "themis.liveActivity") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "themis.liveActivity")
            if !newValue { end() }
        }
    }

    static func update(track: Track?, isPlaying: Bool, position: Double, duration: Double) {
        guard isEnabled else { end(); return }
        guard let track else { end(); return }
        let trackChanged = track.title != lastTitle
        let playChanged = isPlaying != lastIsPlaying
        let stale = Date().timeIntervalSince(lastUpdate) > 30
        guard trackChanged || playChanged || stale else { return }
        lastTitle = track.title
        lastIsPlaying = isPlaying
        lastUpdate = Date()
        let state = ThemisLiveActivityAttributes.ContentState(
            title: track.title, artist: track.artist, isPlaying: isPlaying,
            position: position, duration: duration, updatedAt: Date())
        if let activity {
            Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
        } else {
            Task {
                do {
                    self.activity = try Activity.request(
                        attributes: ThemisLiveActivityAttributes(),
                        content: ActivityContent(state: state, staleDate: nil),
                        pushType: nil)
                } catch {
                    // Live Activities off in Settings, or the system declined.
                    self.activity = nil
                }
            }
        }
    }

    static func end() {
        guard let activity else { return }
        let state = activity.content.state
        Task {
            await activity.end(
                ActivityContent(state: state, staleDate: nil),
                dismissalPolicy: .immediate)
        }
        self.activity = nil
        lastTitle = nil
        lastIsPlaying = nil
    }
}
