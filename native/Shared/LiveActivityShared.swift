import ActivityKit
import Foundation

/// The Live Activity for what's playing. The app starts and updates it;
/// the widget extension renders it (Lock Screen + Dynamic Island).
/// No App Group, no entitlement: just NSSupportsLiveActivities in the
/// app's Info.plist. The payload is tiny (title/artist/position/
/// duration), well under the 4KB cap, and it lives up to 8 hours.
struct ThemisLiveActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var title: String
        var artist: String
        var isPlaying: Bool
        var position: Double
        var duration: Double
        var updatedAt: Date
    }
}
