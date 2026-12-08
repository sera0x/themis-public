import AVFoundation
import Foundation

/// On-device song cache + probe, merged (56a).
///
/// A direct googlevideo URL never reaches AVPlayer raw. The player gets a
/// `themis://<videoId>` asset whose resource loader is this class. The
/// loader fetches the audio in 2 MB chunks with the minting client's
/// headers and writes each chunk into the cache file for the video id.
///
/// The first chunk IS the probe (Opentune): it is validated the way a
/// probe is (2xx or 416, audio content type, at least 16 KB of body), so
/// a dead URL is refused before the player ever sees it -- and the chunk
/// is already cached, so the probe is never downloaded twice. Later
/// chunks fill the file; replays and seeks read from disk.
///
/// Cap 512 MB, LRU by file modification date, evicted after each write
/// and on first use. Keyed by video id, not URL: a re-resolve of the
/// same video reuses the file. A previous session's file is trusted
/// only when its meta says it is complete; a partial file is deleted
/// and re-downloaded (a partial file has holes the in-memory range list
/// does not know about, and serving a hole as audio would corrupt
/// playback).
final class SongCache: NSObject, AVAssetResourceLoaderDelegate {
    static let shared = SongCache()

    /// The delegate queue: all loader state lives here.
    let queue = DispatchQueue(label: "themis.songcache")

    private let chunkSize: Int64 = 2 * 1024 * 1024
    private let maxBytes: Int64 = 512 * 1024 * 1024

    private struct Ticket {
        let url: URL
        let headers: [String: String]
        /// Minting client ("VR"/"VISION"); "" when unknown (a URL saved
        /// from a previous session). Only a known client gets a refusal
        /// report -- an unknown one cannot be blamed.
        let client: String
    }

    private struct Meta: Codable {
        let total: Int64
    }

    private final class Entry {
        let videoId: String
        let fileURL: URL
        var totalLength: Int64?
        var downloaded: [Range<Int64>] = []
        var fetching: Set<Int64> = []
        var pending: [AVAssetResourceLoadingRequest] = []
        var firstFetchAt: Date?
        init(videoId: String, fileURL: URL) {
            self.videoId = videoId
            self.fileURL = fileURL
        }
    }

    private var tickets: [String: Ticket] = [:]
    private var entries: [String: Entry] = [:]
    private var evictedAtStart = false

    private var cacheDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("themis-songs", isDirectory: true)
    }

    private func fileURL(for videoId: String) -> URL {
        cacheDir.appendingPathComponent(videoId + ".m4a")
    }

    private func metaURL(for videoId: String) -> URL {
        cacheDir.appendingPathComponent(videoId + ".meta")
    }

    /// Rolling loader throughput for a video (kbps), from the first
    /// chunk fetch to now. Nil when nothing has been downloaded yet.
    /// Called from the main actor only (it takes the loader queue).
    static func throughputKbps(videoId: String) -> Double? {
        shared.queue.sync {
            guard let entry = shared.entries[videoId],
                  let start = entry.firstFetchAt else { return nil }
            let bytes = entry.downloaded.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) }
            let elapsed = Date().timeIntervalSince(start)
            guard bytes > 0, elapsed > 0 else { return nil }
            return Double(bytes) * 8 / elapsed / 1000
        }
    }

    /// Total length the loader learned for a video (from Content-Range),
    /// if any. Called from the main actor only.
    static func totalLength(videoId: String) -> Int64? {
        shared.queue.sync { shared.entries[videoId]?.totalLength }
    }

    /// Hand the player a `themis://` asset URL for a resolved direct URL.
    /// The ticket (real URL + minting headers + client) is what the
    /// loader fetches with; the asset itself carries no HTTP headers.
    func prepare(videoId: String, url: URL, headers: [String: String], client: String) -> URL {
        queue.sync {
            tickets[videoId] = Ticket(url: url, headers: headers, client: client)
        }
        return URL(string: "themis:///\(videoId)")!
    }

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let videoId = loadingRequest.request.url?.lastPathComponent,
              !videoId.isEmpty else { return false }
        // All state work happens on the serial queue; the delegate call
        // itself just hands the request over.
        queue.async { [weak self] in self?.handle(loadingRequest, videoId: videoId) }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        queue.async { [weak self] in
            guard let self else { return }
            for entry in self.entries.values {
                entry.pending.removeAll { $0 === loadingRequest }
            }
        }
    }

    // MARK: - Request handling (all on `queue`)

    private func handle(_ request: AVAssetResourceLoadingRequest, videoId: String) {
        evictIfNeededOnce()
        guard let ticket = tickets[videoId] else {
            request.finishLoading(with: NSError(domain: "THEMIS", code: -1,
                userInfo: [NSLocalizedDescriptionKey: "no song-cache ticket for \(videoId)"]))
            return
        }
        let entry = entry(for: videoId)
        entry.pending.append(request)
        fulfillPending(for: entry, ticket: ticket)
    }

    private func entry(for videoId: String) -> Entry {
        if let existing = entries[videoId] { return existing }
        let url = fileURL(for: videoId)
        let entry = Entry(videoId: videoId, fileURL: url)
        if let meta = readMeta(videoId: videoId),
           let size = fileSize(of: url), size == meta.total {
            entry.totalLength = meta.total
            entry.downloaded = [0..<meta.total]
        } else {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: metaURL(for: videoId))
        }
        entries[videoId] = entry
        return entry
    }

    private func fulfillPending(for entry: Entry, ticket: Ticket) {
        var i = 0
        while i < entry.pending.count {
            let request = entry.pending[i]
            guard let dataRequest = request.dataRequest else {
                entry.pending.remove(at: i)
                request.finishLoading()
                continue
            }
            if let info = request.contentInformationRequest, let total = entry.totalLength {
                info.contentType = "audio/mp4"
                info.contentLength = total
                info.isByteRangeAccessSupported = true
            }
            let wantEnd: Int64
            if dataRequest.requestsAllDataToEndOfResource, let total = entry.totalLength {
                wantEnd = total
            } else {
                wantEnd = dataRequest.requestedOffset + Int64(dataRequest.requestedLength)
            }
            let from = dataRequest.currentOffset
            if from >= wantEnd {
                request.finishLoading()
                entry.pending.remove(at: i)
                continue
            }
            // Serve what is already downloaded.
            let available = contiguousAvailable(from: from, in: entry)
            if available > from {
                let take = min(available, wantEnd)
                if let data = readData(videoId: entry.videoId, from: from, length: take - from) {
                    dataRequest.respond(with: data)
                    if take >= wantEnd {
                        request.finishLoading()
                        entry.pending.remove(at: i)
                        continue
                    }
                }
            }
            // Not covered: fetch the chunk containing the next byte
            // unless it is already in flight. The request stays pending
            // and is fulfilled when the chunk lands.
            fetchChunk(entry: entry, ticket: ticket, startingAt: dataRequest.currentOffset)
            i += 1
        }
    }

    private func contiguousAvailable(from offset: Int64, in entry: Entry) -> Int64 {
        for range in entry.downloaded {
            if range.contains(offset) { return range.upperBound }
            if range.lowerBound > offset { break }
        }
        return offset
    }

    private func readData(videoId: String, from offset: Int64, length: Int64) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL(for: videoId)) else { return nil }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(offset))
            return try handle.read(upToCount: Int(length))
        } catch { return nil }
    }

    private func fetchChunk(entry: Entry, ticket: Ticket, startingAt offset: Int64) {
        let chunkStart = (offset / chunkSize) * chunkSize
        guard !entry.fetching.contains(chunkStart) else { return }
        if let total = entry.totalLength, chunkStart >= total { return }
        if entry.firstFetchAt == nil { entry.firstFetchAt = Date() }
        entry.fetching.insert(chunkStart)
        Task { [weak self] in
            guard let self else { return }
            let outcome = await self.downloadChunk(videoId: entry.videoId, ticket: ticket, start: chunkStart)
            self.queue.async { [weak self] in
                guard let self else { return }
                entry.fetching.remove(chunkStart)
                switch outcome.result {
                case .ok:
                    if outcome.count > 0 {
                        self.mergeDownloaded(entry: entry, range: outcome.start..<(outcome.start + outcome.count))
                        if let total = outcome.total { entry.totalLength = total }
                        self.writeMetaIfComplete(entry: entry)
                        self.evictIfNeeded()
                    }
                    self.fulfillPending(for: entry, ticket: ticket)
                case .refused:
                    if ticket.client == "VR" || ticket.client == "VISION" {
                        OnDeviceResolver.reportPlaybackRefused(videoId: entry.videoId, client: ticket.client, httpCode: 403)
                    }
                    self.failPending(for: entry, code: 403)
                case .unreachable:
                    self.failPending(for: entry, code: -1009)
                }
            }
        }
    }

    private enum ChunkResult { case ok, refused, unreachable }

    private struct ChunkOutcome {
        let result: ChunkResult
        let start: Int64
        let count: Int64
        let total: Int64?
    }

    /// One chunk fetch. The first chunk (offset 0) is the probe: it must
    /// carry at least 16 KB, or the URL is not a real stream. Later
    /// chunks only need a 2xx/416, an audio content type, and a
    /// non-empty body -- a short tail chunk is a legitimate end of file.
    private func downloadChunk(videoId: String, ticket: Ticket, start: Int64) async -> ChunkOutcome {
        let end = start + chunkSize - 1
        var request = URLRequest(url: ticket.url)
        request.httpMethod = "GET"
        request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        for (k, v) in ticket.headers { request.setValue(v, forHTTPHeaderField: k) }
        request.timeoutInterval = 30
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else {
            return ChunkOutcome(result: .unreachable, start: start, count: 0, total: nil)
        }
        if [403, 404, 410].contains(http.statusCode) {
            return ChunkOutcome(result: .refused, start: start, count: 0, total: nil)
        }
        guard (200...299).contains(http.statusCode) || http.statusCode == 416 else {
            return ChunkOutcome(result: .unreachable, start: start, count: 0, total: nil)
        }
        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        guard contentType.hasPrefix("audio/") else {
            return ChunkOutcome(result: .unreachable, start: start, count: 0, total: nil)
        }
        if http.statusCode == 416 {
            // Range past the end: nothing to write, the entry is complete
            // up to the known total.
            return ChunkOutcome(result: .ok, start: start, count: 0, total: nil)
        }
        guard !data.isEmpty else {
            return ChunkOutcome(result: .unreachable, start: start, count: 0, total: nil)
        }
        if start == 0, data.count < 16 * 1024 {
            return ChunkOutcome(result: .unreachable, start: start, count: 0, total: nil)
        }
        // Total length from Content-Range ("bytes 0-2097151/12345678");
        // a 200 (full response) carries it in Content-Length instead.
        var total: Int64?
        if let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
           let slash = contentRange.lastIndex(of: "/") {
            total = Int64(contentRange[contentRange.index(after: slash)...])
        } else if http.statusCode == 200 {
            total = Int64(data.count)
        }
        // Write the chunk at its offset (own handle; disjoint offsets
        // make concurrent chunk writes safe).
        let url = fileURL(for: videoId)
        do {
            try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(start))
            try handle.write(contentsOf: data)
        } catch {
            return ChunkOutcome(result: .unreachable, start: start, count: 0, total: total)
        }
        return ChunkOutcome(result: .ok, start: start, count: Int64(data.count), total: total)
    }

    private func failPending(for entry: Entry, code: Int) {
        let error = NSError(domain: "THEMIS", code: code,
            userInfo: [NSLocalizedDescriptionKey: "song cache fetch failed (\(code))"])
        for request in entry.pending { request.finishLoading(with: error) }
        entry.pending.removeAll()
    }

    private func mergeDownloaded(entry: Entry, range: Range<Int64>) {
        var ranges = entry.downloaded + [range]
        ranges.sort { $0.lowerBound < $1.lowerBound }
        var merged: [Range<Int64>] = []
        for r in ranges {
            if let last = merged.last, r.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, r.upperBound)
            } else {
                merged.append(r)
            }
        }
        entry.downloaded = merged
    }

    // MARK: - Cache files

    private func fileSize(of url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else { return nil }
        return Int64(size)
    }

    private func readMeta(videoId: String) -> Meta? {
        guard let data = try? Data(contentsOf: metaURL(for: videoId)) else { return nil }
        return try? JSONDecoder().decode(Meta.self, from: data)
    }

    private func writeMetaIfComplete(entry: Entry) {
        guard let total = entry.totalLength,
              let first = entry.downloaded.first,
              first.lowerBound == 0, first.upperBound >= total else { return }
        guard let data = try? JSONEncoder().encode(Meta(total: total)) else { return }
        try? data.write(to: metaURL(for: entry.videoId), options: .atomic)
    }

    private func evictIfNeededOnce() {
        guard !evictedAtStart else { return }
        evictedAtStart = true
        evictIfNeeded()
    }

    private func evictIfNeeded() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        var total: Int64 = 0
        var songs: [(url: URL, size: Int64, date: Date)] = []
        for url in files where url.pathExtension == "m4a" {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize, let date = values.contentModificationDate else { continue }
            total += Int64(size)
            songs.append((url, Int64(size), date))
        }
        guard total > maxBytes else { return }
        for song in songs.sorted(by: { $0.date < $1.date }) {
            if total <= maxBytes { break }
            try? fm.removeItem(at: song.url)
            try? fm.removeItem(at: metaURL(for: song.url.deletingPathExtension().lastPathComponent))
            total -= song.size
        }
    }
}
