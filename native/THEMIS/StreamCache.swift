import Foundation

/// Cache for recently STREAMED audio (1.17ds): a song you already
/// streamed plays from disk instead of re-downloading the full file.
/// Explicit downloads (DownloadStore) are separate and never evicted;
/// this cache is automatic and LRU-evicted under a size cap. Audio
/// quality is untouched -- it stores the exact file the player
/// streamed. Files are quality-keyed (build 87): a low rendition
/// cached on mobile data must never serve a High play. Legacy
/// unkeyed files are unknown-rendition, so they only serve Data
/// saver, never High.
final class StreamCache: @unchecked Sendable {
    static let shared = StreamCache()

    /// Keep at most this much streamed audio on disk.
    private static let maxBytes: Int64 = 500 * 1024 * 1024

    private let directory: URL
    private let indexURL: URL
    private let lock = NSLock()
    private var inFlight: Set<String> = []
    /// videoId -> (trackId, lastAccess). Persisted as JSON.
    private var index: [String: IndexRow] = [:]

    private struct IndexRow: Codable {
        var trackId: String?
        var lastAccess: Date
        /// Build 177 identity stamp: title this file was cached
        /// for. Rows without it were purged once (identityV2).
        var title: String? = nil
    }

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = support.appendingPathComponent("stream-cache", isDirectory: true)
        indexURL = directory.appendingPathComponent("index.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var backupValues = URLResourceValues()
        backupValues.isExcludedFromBackup = true
        var mutableDirectory = directory
        try? mutableDirectory.setResourceValues(backupValues)
        loadIndex()
        // Build 177: legacy stream-cache rows carry no title
        // identity stamp, so a wrong-song file cached under a
        // trackId (Dupe/Omo Ope class) would stick forever.
        // This cache is disposable LRU, never user downloads:
        // purge it once, then only identity-stamped rows serve.
        if !UserDefaults.standard.bool(forKey: "streamCache.identityV2") {
            UserDefaults.standard.set(true, forKey: "streamCache.identityV2")
            lock.withLock {
                for key in index.keys {
                    try? FileManager.default.removeItem(
                        at: directory.appendingPathComponent(Self.filename(key)))
                }
                index = [:]
                saveIndex()
            }
        }
    }

    private static func filename(_ key: String) -> String {
        key + ".m4a"
    }

    private static func key(_ videoId: String, quality: String) -> String {
        videoId + "-" + quality
    }

    /// A cached file for a track, by the track itself first (a stream
    /// cached under an older video id still counts when the catalogue
    /// swapped the id), then by video id. Touching the access time
    /// keeps a replayed song from being evicted.
    func localURL(for track: Track, wantHigh: Bool = true) -> URL? {
        lock.withLock {
            // High file serves any play (already on disk, no data cost);
            // low/legacy files serve Data saver only.
            let qualities = wantHigh ? ["high"] : ["high", "low"]
            for quality in qualities {
                if let key = index.first(where: {
                    $0.value.trackId == track.id && $0.key.hasSuffix("-" + quality)
                        && OnDeviceResolver.identityAccept(
                            resolvedTitle: $0.value.title ?? "", title: track.title)
                })?.key, let url = fileIfExists(key) {
                    touch(videoId: key)
                    return url
                }
                if let videoId = track.videoId,
                   let url = fileIfExists(Self.key(videoId, quality: quality)) {
                    touch(videoId: Self.key(videoId, quality: quality))
                    return url
                }
            }
            if !wantHigh {
                if let key = index.first(where: {
                    $0.value.trackId == track.id
                        && !$0.key.hasSuffix("-high") && !$0.key.hasSuffix("-low")
                })?.key, let url = fileIfExists(key) {
                    touch(videoId: key)
                    return url
                }
                if let videoId = track.videoId, let url = fileIfExists(videoId) {
                    touch(videoId: videoId)
                    return url
                }
            }
            return nil
        }
    }

    private func fileIfExists(_ videoId: String) -> URL? {
        let url = directory.appendingPathComponent(Self.filename(videoId))
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Fetch the proxy file in the background while the track plays.
    /// Fire and forget: playback never waits on it, and a failed fetch
    /// just means the next play streams again. Skips when already
    /// cached or already fetching.
    func store(track: Track, sourceURL: URL,
               headers: [String: String]? = nil,
               qualityOverride: String? = nil) async {
        guard let videoId = track.videoId, !videoId.isEmpty else { return }
        let quality = qualityOverride ?? (URLComponents(url: sourceURL, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "quality" }?.value == "low" ? "low" : "high")
        let key = Self.key(videoId, quality: quality)
        let already: Bool = lock.withLock {
            if fileIfExists(key) != nil || inFlight.contains(key) {
                return true
            }
            inFlight.insert(key)
            return false
        }
        guard !already else { return }
        defer { lock.withLock { inFlight.remove(key) } }
        var request = URLRequest(url: sourceURL)
        // Bundle 185: direct googlevideo URLs need the resolver
        // headers or the CDN 403s the cache fetch.
        headers?.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.setValue("bytes=0-", forHTTPHeaderField: "Range")
        // Bundle 182: download to a file, never whole-song Data
        // in memory beside the playing item (a long track is
        // 10-20MB held + copied on write, in the background).
        guard let (tmpURL, response) = try? await URLSession.shared.download(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) || http.statusCode == 206,
              let size = (try? FileManager.default.attributesOfItem(
                  atPath: tmpURL.path)[.size] as? NSNumber)?.intValue,
              size > 0 else { return }
        let dest = directory.appendingPathComponent(Self.filename(key))
        try? FileManager.default.removeItem(at: dest)
        do { try FileManager.default.moveItem(at: tmpURL, to: dest) }
        catch { return }
        lock.withLock {
            index[key] = IndexRow(trackId: track.id, lastAccess: Date(),
                                  title: track.title)
            saveIndex()
            evictIfNeeded()
        }
    }

    /// Called with the lock held.
    private func touch(videoId: String) {
        index[videoId]?.lastAccess = Date()
        saveIndex()
    }

    /// Called with the lock held.
    private func evictIfNeeded() {
        var total: Int64 = 0
        var sizes: [String: Int64] = [:]
        for videoId in index.keys {
            let url = directory.appendingPathComponent(Self.filename(videoId))
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            sizes[videoId] = size
            total += size
        }
        guard total > Self.maxBytes else { return }
        let ordered = index.keys.sorted { (index[$0]?.lastAccess ?? .distantPast) < (index[$1]?.lastAccess ?? .distantPast) }
        for videoId in ordered {
            if total <= Self.maxBytes { break }
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(Self.filename(videoId)))
            total -= sizes[videoId] ?? 0
            index.removeValue(forKey: videoId)
        }
        saveIndex()
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let stored = try? JSONDecoder().decode([String: IndexRow].self, from: data) else { return }
        index = stored
    }

    /// Called with the lock held.
    private func saveIndex() {
        guard let data = try? JSONEncoder().encode(index) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }
}
