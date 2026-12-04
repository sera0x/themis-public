import Foundation
import Observation

/// Offline copies of tracks. The web player can hand a file to the browser
/// cache; the app keeps the actual audio on disk, so a plane, a tunnel or a
/// dead network still plays the songs that were downloaded.
///
/// Files live in Application Support (not Caches) because iOS may evict
/// Caches whenever it wants, which would silently undo a download.
@MainActor
@Observable
final class DownloadStore {
    static let shared = DownloadStore()

    enum State: Equatable {
        case downloading(Double)
        case done
        case failed(String)
    }

    struct Item: Identifiable, Equatable {
        var id: String { videoId }
        let videoId: String
        var title: String
        var artist: String
        var bytes: Int64
        /// Catalogue length, kept so a downloaded track still shows its
        /// duration offline (the Downloads list builds its Tracks from
        /// this index, not from the server).
        var durationMs: Int?
        var state: State
    }

    private(set) var items: [String: Item] = [:]

    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var observations: [String: NSKeyValueObservation] = [:]

    private let directory: URL
    private let indexURL: URL

    private struct Stored: Codable {
        let video_id: String
        let title: String
        let artist: String
        let bytes: Int64
        /// Optional so an index written before this existed still decodes.
        var durationMs: Int?
    }

    nonisolated private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = .shared
        config.httpShouldSetCookies = true
        config.timeoutIntervalForResource = 900
        config.waitsForConnectivity = true
        return URLSession(configuration: config)
    }()

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask)[0]
        directory = support.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        indexURL = directory.appendingPathComponent("index.json")
        load()
    }

    // MARK: - Disk

    nonisolated private static func filename(_ videoId: String) -> String {
        // Video ids are already URL-safe; sanitise anyway so nothing can shape
        // a path.
        videoId.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } + ".m4a"
    }

    nonisolated private static func destination(_ videoId: String) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("Downloads", isDirectory: true)
        return dir.appendingPathComponent(filename(videoId))
    }

    func localURL(_ videoId: String?) -> URL? {
        guard let videoId, !videoId.isEmpty else { return nil }
        let url = Self.destination(videoId)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func isDownloaded(_ videoId: String?) -> Bool {
        localURL(videoId) != nil
    }

    func state(of videoId: String?) -> State? {
        guard let videoId else { return nil }
        return items[videoId]?.state
    }

    var downloaded: [Item] {
        items.values
            .filter { $0.state == .done }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var totalBytes: Int64 {
        items.values.filter { $0.state == .done }.reduce(0) { $0 + $1.bytes }
    }

    var activeCount: Int {
        items.values.filter { if case .downloading = $0.state { return true }; return false }.count
    }

    func sizeText(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useMB, .useGB]
        return formatter.string(fromByteCount: bytes)
    }

    // MARK: - Downloading

    func download(_ track: Track) {
        guard let videoId = track.videoId, !videoId.isEmpty else { return }
        if isDownloaded(videoId) {
            items[videoId]?.state = .done
            return
        }
        if tasks[videoId] != nil { return }
        guard let url = API.audioURL(videoId: videoId) else { return }

        items[videoId] = Item(videoId: videoId, title: track.title, artist: track.artist,
                              bytes: 0, durationMs: track.durationMs, state: .downloading(0))

        var request = URLRequest(url: url)
        // Same rendition AVPlayer decodes, and a plain full-file GET so the
        // server can keep a copy of exactly this encoding.
        request.setValue("bytes=0-", forHTTPHeaderField: "Range")
        request.timeoutInterval = 60

        let task = Self.session.downloadTask(with: request) { temp, response, error in
            let destination = Self.destination(videoId)
            var moved = false
            var failure: String?
            if let error {
                failure = error.localizedDescription
            } else if let temp {
                try? FileManager.default.removeItem(at: destination)
                do {
                    try FileManager.default.moveItem(at: temp, to: destination)
                    moved = FileManager.default.fileExists(atPath: destination.path)
                } catch {
                    failure = "Could not save the file."
                }
            } else if let code = (response as? HTTPURLResponse)?.statusCode, code >= 400 {
                failure = "Server returned \(code)"
            } else {
                failure = "The download was empty."
            }
            Task { @MainActor in
                DownloadStore.shared.finish(videoId: videoId, track: track,
                                            moved: moved, failure: failure)
            }
        }

        observations[videoId] = task.progress.observe(\.fractionCompleted) { progress, _ in
            let value = progress.fractionCompleted
            Task { @MainActor in
                DownloadStore.shared.progress(videoId, value)
            }
        }
        tasks[videoId] = task
        task.resume()
    }

    private func progress(_ videoId: String, _ value: Double) {
        guard var item = items[videoId] else { return }
        if case .done = item.state { return }
        item.state = .downloading(min(0.99, max(0, value)))
        items[videoId] = item
    }

    private func finish(videoId: String, track: Track, moved: Bool, failure: String?) {
        tasks[videoId] = nil
        observations[videoId] = nil
        var item = items[videoId]
            ?? Item(videoId: videoId, title: track.title, artist: track.artist,
                    bytes: 0, durationMs: track.durationMs, state: .downloading(0))
        if moved {
            let url = Self.destination(videoId)
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            item.bytes = size
            item.state = .done
            ToastCenter.shared.show("Downloaded.")
        } else {
            item.state = .failed(failure ?? "Download failed.")
            ToastCenter.shared.show(failure ?? "Download failed.")
        }
        items[videoId] = item
        save()
    }

    func cancel(_ videoId: String) {
        tasks[videoId]?.cancel()
        tasks[videoId] = nil
        observations[videoId] = nil
        if case .done = items[videoId]?.state ?? .done { return }
        items[videoId] = nil
    }

    func remove(_ videoId: String) {
        cancel(videoId)
        try? FileManager.default.removeItem(at: Self.destination(videoId))
        items[videoId] = nil
        save()
    }

    func removeAll() {
        for (videoId, _) in items {
            remove(videoId)
        }
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        items.removeAll()
        save()
    }

    // MARK: - Index

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let stored = try? JSONDecoder().decode([Stored].self, from: data) else { return }
        for row in stored {
            let url = directory.appendingPathComponent(Self.filename(row.video_id))
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            items[row.video_id] = Item(videoId: row.video_id, title: row.title,
                                       artist: row.artist, bytes: row.bytes,
                                       durationMs: row.durationMs, state: .done)
        }
    }

    private func save() {
        let rows = downloaded.map {
            Stored(video_id: $0.videoId, title: $0.title, artist: $0.artist, bytes: $0.bytes,
                   durationMs: $0.durationMs)
        }
        guard let data = try? JSONEncoder().encode(rows) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }
}
