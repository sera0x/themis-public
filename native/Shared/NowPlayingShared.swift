import Foundation
import UIKit

/// The one contract between the app and its widgets. Both targets compile this
/// file: the player writes a small snapshot (and the current cover) into the
/// shared App Group, the widget timeline reads it.
/// The THEMIS server, shared by the app and the widget. The widget
/// target cannot see API.swift, so the base URL lives here.
enum ThemisServer {
    static let baseURL = URL(string: "https://162-35-186-116.sslip.io")!
}

enum ThemisGroup {
    static let identifier = "group.app.themis.player"
    static let snapshotKey = "themis.nowplaying"
    static let artworkName = "nowplaying.jpg"

    static var defaults: UserDefaults? {
        // If the App Group is not in the signing profile (e.g. re-signed
        // with a different bundle ID), suiteName returns nil and the widget
        // snapshot silently did nothing. Fall back to standard defaults.
        UserDefaults(suiteName: identifier) ?? .standard
    }

    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }

    static var artworkURL: URL? {
        container?.appendingPathComponent(artworkName)
    }
}

struct NowPlayingSnapshot: Codable, Equatable {
    var title: String
    var artist: String
    var album: String?
    var isPlaying: Bool
    var position: Double
    var duration: Double
    var updatedAt: Date

    static func load() -> NowPlayingSnapshot? {
        guard let data = ThemisGroup.defaults?.data(forKey: ThemisGroup.snapshotKey) else { return nil }
        return try? JSONDecoder().decode(NowPlayingSnapshot.self, from: data)
    }

    static func save(_ snapshot: NowPlayingSnapshot) {
        guard let defaults = ThemisGroup.defaults,
              let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: ThemisGroup.snapshotKey)
    }

    static func clear() {
        ThemisGroup.defaults?.removeObject(forKey: ThemisGroup.snapshotKey)
        if let art = ThemisGroup.artworkURL {
            try? FileManager.default.removeItem(at: art)
        }
    }

    /// What to show on the widget's scrub line. Playback only advances between
    /// timeline reloads, so the elapsed time since the snapshot is added while
    /// the track is playing.
    var estimatedPosition: Double {
        guard isPlaying else { return position }
        return min(duration, position + max(0, Date().timeIntervalSince(updatedAt)))
    }

    var fraction: Double {
        guard duration > 1 else { return 0 }
        return min(1, max(0, estimatedPosition / duration))
    }
}

/// Writes the snapshot and the cover file. Kept separate from the player so the
/// widget target can compile without AVFoundation.
enum NowPlayingStore {
    static func publish(title: String, artist: String, album: String?,
                        isPlaying: Bool, position: Double, duration: Double) {
        let snapshot = NowPlayingSnapshot(title: title, artist: artist, album: album,
                                          isPlaying: isPlaying, position: position,
                                          duration: duration, updatedAt: Date())
        NowPlayingSnapshot.save(snapshot)
    }

    static func publishArtwork(_ image: UIImage) {
        guard let url = ThemisGroup.artworkURL,
              let data = image.jpegData(compressionQuality: 0.82) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func clear() {
        NowPlayingSnapshot.clear()
    }
}
