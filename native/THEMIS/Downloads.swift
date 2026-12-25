import Foundation
import Observation

/// Offline copies of tracks. The web player can hand a file to the browser
/// cache; the app keeps the actual audio on disk, so a plane, a tunnel or a
/// dead network still plays the songs that were downloaded.
///
/// Files live in Application Support (not Caches) because iOS may evict
/// Caches whenever it wants, which would silently undo a download.
///
/// 1.17dd: downloads run on a BACKGROUND URLSession, so they keep going
/// when the app is backgrounded, suspended or terminated, and hand the
/// finished file back on relaunch. A foreground (default) session dies
/// with the app, which is why downloads used to stop the moment the user
/// left the app. Background sessions cannot use completion-handler tasks,
/// so this store is the session's delegate: progress, completion and
/// errors all arrive as delegate callbacks, on any queue, and hop to the
/// main actor to update state.
/// A download interrupted mid-flight is NOT restarted from zero: the
/// session hands back resume data, which is saved to disk and used to
/// resume the same transfer on the next attempt (or automatically when
/// the app relaunches and finds the transfer gone). The old 60s request
/// timeout is gone too: on a slow connection it killed a healthy
/// transfer halfway, and the retry then started from byte zero.
@MainActor
@Observable
final class DownloadStore: NSObject, URLSessionDownloadDelegate {
    static let shared = DownloadStore()

    /// The background session's identifier. Stable across launches: iOS
    /// replays pending delegate events to the session recreated with
    /// this identifier, which is how a download that finished while the
    /// app was away gets marked done instead of lost.
    static let backgroundIdentifier = "app.themis.downloads"

    enum State: Equatable {
        /// Waiting for a free slot (at most `maxConcurrent` transfers
        /// run at once; a bulk playlist download used to start every
        /// song at the same time and they starved each other).
        case queued
        case downloading(Double)
        /// Held by the user, progress kept; resume data on disk lets
        /// it continue instead of restarting.
        case paused(Double)
        case done
        case failed(String)

        var progress: Double {
            switch self {
            case .downloading(let p), .paused(let p): return p
            case .done: return 1
            case .queued, .failed: return 0
            }
        }
        var isPending: Bool {
            switch self {
            case .queued, .downloading, .paused: return true
            case .done, .failed: return false
            }
        }
    }

    /// Inkmic pattern: a small fixed number of transfers at a time,
    /// the rest wait in the queue.
    static let maxConcurrent = 3

    struct Item: Identifiable, Equatable {
        var id: String { videoId }
        let videoId: String
        /// The catalogue track this download belongs to (1.17ds): a
        /// song's video id can change after download (dead video
        /// swapped for an alternate), and the track id is what lets
        /// playback find the file under the new id.
        var trackId: String? = nil
        var title: String
        var artist: String
        var bytes: Int64
        /// Catalogue length, kept so a downloaded track still shows its
        /// duration offline (the Downloads list builds its Tracks from
        /// this index, not from the server).
        var durationMs: Int?
        /// Cover URL kept so the Downloads list still has artwork
        /// offline (it builds its Tracks from this index).
        var thumbnail: String? = nil
        /// FIFO position in the queue; bulk downloads keep playlist
        /// order instead of dictionary order.
        var order: Int64 = 0
        var state: State
    }

    private(set) var items: [String: Item] = [:]

    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var retryAttempts: [String: Int] = [:]
    private var lastProgressAt: [String: Date] = [:]
    /// Earliest time a queued retry may start (bounded backoff).
    private var retryAfter: [String: Date] = [:]
    /// Transfers the user just paused: their cancel error must not be
    /// read as a failure (or trigger the auto-retry).
    private var pausing: Set<String> = []
    /// Transfers the stall watchdog cancelled: their resume data
    /// points at the dead request and must not be re-saved by
    /// didCompleteWithError, or the retry resumes the same stall.
    nonisolated(unsafe) private var watchdogCancelled: Set<String> = []
    nonisolated private let watchdogLock = NSLock()
    /// Songs whose on-device resolve is in flight (no task yet):
    /// they occupy a queue slot and must not be self-healed/re-started.
    private var resolving: [String: UUID] = [:]
    private var nextOrder: Int64 = 1
    /// False until the first reconcile has re-attached background
    /// transfers; pumping before that could start a second transfer
    /// for a song iOS is already downloading.
    private var reconciled = false
    /// Global pause (the queue pill). Persisted: reopening the app
    /// must not undo an explicit pause. Queued songs stay queued.
    private(set) var queuePaused = UserDefaults.standard.bool(forKey: "downloads.queuePaused")

    private let directory: URL
    private let indexURL: URL
    private let pendingURL: URL

    private struct Stored: Codable {
        let video_id: String
        let title: String
        let artist: String
        let bytes: Int64
        /// Optional so an index written before this existed still decodes.
        var durationMs: Int?
        /// Optional so an index written before this existed still decodes.
        var track_id: String?
        var thumbnail: String?
        var order: Int64?
        /// Pending state: queued / downloading / paused / failed.
        /// Absent in rows written before the queue existed.
        var state: String?
        var progress: Double?
        var error: String?
    }

    /// Created in init, not lazy: @Observable cannot track a lazy
    /// property whose initialiser references self, and a background
    /// session must exist from launch so iOS can replay pending
    /// delegate events to it. IUO because the session needs self as its
    /// delegate, which is only legal once every other stored property
    /// is set (an IUO counts as initialised to nil until then).
    private var session: URLSession!

    /// The completion handler iOS gave the app for background events.
    /// Called once the session has delivered every pending event.
    private var backgroundCompletionHandler: (() -> Void)?

    /// Called from the app delegate when iOS wakes the app for this
    /// session's events. The session already exists from init, so iOS
    /// replays the pending delegate callbacks to it.
    func handleBackgroundEvents(completionHandler: @escaping () -> Void) {
        backgroundCompletionHandler = completionHandler
        reconcile()
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            DownloadStore.shared.backgroundCompletionHandler?()
            DownloadStore.shared.backgroundCompletionHandler = nil
        }
    }

    private override init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask)[0]
        directory = support.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        indexURL = directory.appendingPathComponent("index.json")
        pendingURL = directory.appendingPathComponent("pending.json")
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: Self.backgroundIdentifier)
        config.httpCookieStorage = .shared
        config.httpShouldSetCookies = true
        // A download may legitimately wait hours for connectivity or for
        // the app to be woken; the old 900s resource timeout could kill
        // a queued transfer. A day is the practical bound.
        config.timeoutIntervalForResource = 86400
        config.waitsForConnectivity = true
        config.sessionSendsLaunchEvents = true
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        load()
        reconcile()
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

    /// Where an interrupted transfer's resume data lives, so the next
    /// attempt (or the next launch) continues it instead of restarting.
    nonisolated private static func resumeDataURL(_ videoId: String) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("Downloads", isDirectory: true)
        return dir.appendingPathComponent("resume-" + filename(videoId) + ".data")
    }

    nonisolated private static func loadResumeData(_ videoId: String) -> Data? {
        // Resume data embeds the original signed URL, which is
        // IP-bound: after ~15 min (or an IP change inside that
        // window) resuming it can only 403/stall, and the retry
        // loop replayed it 3x. Stale resume data is dropped so
        // the attempt re-resolves fresh instead.
        let url = resumeDataURL(videoId)
        if let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? nil,
           Date().timeIntervalSince(modified) > 900 {
            clearResumeData(videoId)
            return nil
        }
        return try? Data(contentsOf: url)
    }

    nonisolated private static func saveResumeData(_ data: Data, videoId: String) {
        try? data.write(to: resumeDataURL(videoId), options: .atomic)
    }

    nonisolated private static func clearResumeData(_ videoId: String) {
        try? FileManager.default.removeItem(at: resumeDataURL(videoId))
    }

    func localURL(_ videoId: String?) -> URL? {
        guard let videoId, !videoId.isEmpty else { return nil }
        let url = Self.destination(videoId)
        // Verify before playback trusts it offline: a truncated or
        // error-body file (the old 0 MB "downloads") must not shadow
        // the network route. Same floor the finish path enforces.
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        return size > 100_000 ? url : nil
    }

    /// (1.17ds) Find a downloaded file for a track, by the track
    /// itself first (a download cached under an older video id still
    /// counts when the catalogue swapped the id), then by video id.
    func localURL(for track: Track) -> URL? {
        // Build 177: a trackId link whose stored title is a
        // different song (and whose videoId is not the track's)
        // is a wrong-audio link; never serve it. Explicit
        // downloads are not purged -- the file stays listed
        // under its own title for the user to delete/retry.
        if let hit = items.values.first(where: { $0.trackId == track.id }),
           hit.videoId == track.videoId
            || OnDeviceResolver.identityAccept(resolvedTitle: hit.title,
                                               title: track.title),
           let url = localURL(hit.videoId) { return url }
        return localURL(track.videoId)
    }

    /// The download item for a track, by track id first then video id.
    /// The track menu's size must come from the same item the player
    /// finds, or a video-id swap shows "0 MB" for a file that is there.
    func item(for track: Track) -> Item? {
        if let hit = items.values.first(where: { $0.trackId == track.id }) { return hit }
        guard let videoId = track.videoId else { return nil }
        return items[videoId]
    }

    func isDownloaded(_ videoId: String?) -> Bool {
        localURL(videoId) != nil
    }

    func state(of videoId: String?) -> State? {
        guard let videoId else { return nil }
        return items[videoId]?.state
    }

    /// Menu label for a track's download row, so every song menu
    /// tells the truth about the queue instead of always saying
    /// "Download" (queued/paused/failed included).
    func menuLabel(for track: Track) -> String {
        switch item(for: track)?.state {
        case .queued: return "Queued for download"
        case .downloading(let p): return p > 0 ? "Downloading… \(Int(p * 100))%" : "Preparing download…"
        case .paused: return "Resume download"
        case .failed: return "Retry download"
        case .done, nil: return "Download"
        }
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

    var queuedCount: Int {
        items.values.filter { $0.state == .queued }.count
    }

    var pausedCount: Int {
        items.values.filter { if case .paused = $0.state { return true }; return false }.count
    }

    var failedItems: [Item] {
        items.values
            .filter { if case .failed = $0.state { return true }; return false }
            .sorted { $0.order < $1.order }
    }

    /// Everything not finished, in queue order: the Downloads list's
    /// active/queued/paused/failed section and the global pill.
    var pendingItems: [Item] {
        items.values
            .filter { $0.state != .done }
            .sorted { $0.order < $1.order }
    }

    /// Mean progress across pending songs, for the queue pill.
    var queueProgress: Double {
        let pending = items.values.filter { $0.state.isPending }
        guard !pending.isEmpty else { return 0 }
        return pending.reduce(0) { $0 + $1.state.progress } / Double(pending.count)
    }

    var hasPending: Bool { items.values.contains { $0.state.isPending } }

    /// Failed-only pill dismissal (Excel 2026-12-19: "This thing
    /// never leaves"). The pill showed whenever any failed row
    /// existed -- and failed rows persist across relaunch, so one
    /// old failure pinned the pill above the tab bar forever with
    /// no way to clear it. Now the failed-only pill auto-dismisses
    /// (view timer) and swipes/X clears it; dismissal is keyed to
    /// the exact failed set, so a NEW failure re-shows the pill.
    /// The failed rows themselves stay in Downloads for retry --
    /// dismissing the pill never deletes anything. Active/paused
    /// queues are never dismissed: that pill is live progress.
    private(set) var dismissedFailedSignature: String?

    var failedSignature: String {
        failedItems.map(\.videoId).joined(separator: ",")
    }

    var pillVisible: Bool {
        hasPending
            || (!failedItems.isEmpty
                && dismissedFailedSignature != failedSignature)
    }

    func dismissFailedPill() {
        guard !hasPending, !failedItems.isEmpty else { return }
        dismissedFailedSignature = failedSignature
    }

    func sizeText(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useMB, .useGB]
        return formatter.string(fromByteCount: bytes)
    }

    // MARK: - Downloading

    /// Enqueue only: at most `maxConcurrent` transfers run, the rest
    /// wait their turn in playlist order. Re-tapping Download on a
    /// paused/failed song resumes/retries it.
    func download(_ track: Track) {
        guard let videoId = track.videoId, !videoId.isEmpty else { return }
        if isDownloaded(videoId) {
            if items[videoId] != nil {
                items[videoId]?.state = .done
            } else {
                // File on disk but no index row (cancel raced the
                // finish): adopt it instead of losing the song.
                items[videoId] = Item(videoId: videoId, trackId: track.id, title: track.title,
                                      artist: track.artist, bytes: 0, durationMs: track.durationMs,
                                      thumbnail: track.thumbnailHD ?? track.thumbnail,
                                      order: nextOrder, state: .done)
                nextOrder += 1
            }
            save()
            return
        }
        // An explicit Download tap is intent to download NOW: it lifts
        // a global pause left on from an earlier Pause-all, which
        // otherwise wedged every new song in Queued forever (the pill
        // was the only way out, and nothing said so on the row).
        // Individually paused songs stay paused; only the flag lifts.
        if queuePaused { setQueuePaused(false) }
        if let existing = items[videoId] {
            switch existing.state {
            case .queued, .downloading:
                // Self-heal a wedged row: marked downloading but no
                // live transfer owns it (iOS dropped it, or a stale
                // task entry was pruned). Re-queue and pump instead
                // of the old silent no-op tap.
                if case .downloading = existing.state, tasks[videoId] == nil, resolving[videoId] == nil {
                    var again = existing
                    again.state = .queued
                    items[videoId] = again
                    save()
                }
                pump()
                return
            case .paused, .failed: resume(videoId); return
            case .done:
                // Marked done but the file is gone: queue it again.
                var again = existing
                again.state = .queued
                items[videoId] = again
                save()
                pump()
                return
            }
        }
        items[videoId] = Item(videoId: videoId, trackId: track.id, title: track.title,
                              artist: track.artist, bytes: 0, durationMs: track.durationMs,
                              thumbnail: track.thumbnailHD ?? track.thumbnail,
                              order: nextOrder, state: .queued)
        nextOrder += 1
        save()
        pump()
    }

    /// One-shot read for the nonisolated delegate: was this
    /// transfer watchdog-cancelled (resume data must not return)?
    nonisolated func consumeWatchdogCancel(_ videoId: String) -> Bool {
        watchdogLock.withLock { watchdogCancelled.remove(videoId) != nil }
    }

    /// Public nudge for foreground / Downloads-screen appearance:
    /// a queue that stalled while the app was away (retry backoff
    /// elapsed, transfer dropped) advances without a tap.
    func nudgeQueue() { pump() }

    /// Drop task entries that no longer own a live transfer. A stale
    /// entry counted toward maxConcurrent in pump(), so three of
    /// them wedged the whole queue: every new song sat Queued and
    /// nothing ever started, with no error and no way out but
    /// cancelling rows by hand. A downloading row whose transfer is
    /// gone goes back to the queue; a queued row with a live
    /// transfer is really downloading; suspended transfers resume.
    private func pruneStaleTasks() {
        for (videoId, task) in tasks {
            guard let item = items[videoId] else {
                tasks[videoId] = nil
                continue
            }
            switch item.state {
            case .downloading:
                if task.state == .completed {
                    tasks[videoId] = nil
                    var again = item
                    again.state = .queued
                    items[videoId] = again
                } else if task.state == .suspended {
                    task.resume()
                }
            case .queued:
                if task.state == .running || task.state == .suspended {
                    var live = item
                    live.state = .downloading(0)
                    items[videoId] = live
                    lastProgressAt[videoId] = Date()
                    if task.state == .suspended { task.resume() }
                } else {
                    tasks[videoId] = nil
                }
            case .paused, .done, .failed:
                tasks[videoId] = nil
            }
        }
    }

    /// Start queued transfers while a slot is free. The one place
    /// transfers begin, so the concurrency cap holds for single,
    /// bulk, retry and relaunch-resume alike.
    private func pump() {
        guard reconciled, !queuePaused else { return }
        pruneStaleTasks()
        while max(tasks.values.filter({ $0.state == .running || $0.state == .suspended }).count,
                  items.values.filter({ if case .downloading = $0.state { return true }; return false }).count)
                < Self.maxConcurrent {
            let now = Date()
            guard let next = items.values
                .filter({ $0.state == .queued && tasks[$0.videoId] == nil
                          && (retryAfter[$0.videoId] ?? .distantPast) <= now })
                .sorted(by: { $0.order < $1.order }).first else { return }
            let track = Track(id: next.trackId ?? next.videoId, videoId: next.videoId,
                              title: next.title, artist: next.artist,
                              durationMs: next.durationMs, thumbnail: next.thumbnail)
            startTask(videoId: next.videoId, track: track,
                      resumeData: Self.loadResumeData(next.videoId))
            // startTask marks the row downloading synchronously
            // (resolve runs async); if it did not, don't spin on it.
            if let st = items[next.videoId]?.state, case .queued = st {
                items[next.videoId]?.state = .failed("Download failed — tap to retry.")
                save()
            }
        }
    }

    /// Hold one song: the transfer is cancelled WITH resume data, so
    /// resuming continues the bytes already fetched. Frees its slot
    /// for the next queued song.
    func pause(_ videoId: String) {
        guard var item = items[videoId] else { return }
        switch item.state {
        case .queued:
            item.state = .paused(item.state.progress)
        case .downloading(let progress):
            item.state = .paused(progress)
            if let task = tasks[videoId] {
                pausing.insert(videoId)
                tasks[videoId] = nil
                task.cancel(byProducingResumeData: { data in
                    if let data { Self.saveResumeData(data, videoId: videoId) }
                })
            }
        case .paused, .done, .failed:
            return
        }
        items[videoId] = item
        save()
        pump()
    }

    /// Resume a paused song, or retry a failed one (fresh attempt
    /// budget). Goes back through the queue, so the cap still holds.
    /// Resuming one song also lifts a global pause -- otherwise the
    /// tap would visibly do nothing.
    func resume(_ videoId: String) {
        guard var item = items[videoId] else { return }
        switch item.state {
        case .paused, .failed:
            if case .failed = item.state { retryAttempts[videoId] = nil }
            retryAfter[videoId] = nil
            item.state = .queued
            items[videoId] = item
            if queuePaused { setQueuePaused(false) }
            save()
            pump()
        case .queued, .downloading, .done:
            return
        }
    }

    func retry(_ videoId: String) { resume(videoId) }

    /// The queue pill's pause: hold every running transfer (resume
    /// data kept) and stop the queue advancing. Queued songs stay
    /// queued, paused songs stay paused.
    func pauseAll() {
        setQueuePaused(true)
        for item in items.values {
            if case .downloading = item.state { pause(item.videoId) }
        }
        save()
    }

    /// The queue pill's resume: paused songs rejoin the queue in
    /// their original order and the pump restarts.
    func resumeAll() {
        setQueuePaused(false)
        for (videoId, var item) in items {
            if case .paused = item.state {
                item.state = .queued
                items[videoId] = item
            }
        }
        save()
        pump()
    }

    private func setQueuePaused(_ paused: Bool) {
        queuePaused = paused
        UserDefaults.standard.set(paused, forKey: "downloads.queuePaused")
    }

    /// Create (or resume) the transfer for a track.
    ///
    /// PHONE FIRST, like playback (build 129): the stream URL is
    /// resolved on this phone (OnDeviceResolver, anonymous plain
    /// clients) and the bytes come straight from googlevideo on the
    /// phone's own IP. Downloads used to go ONLY through the server
    /// proxy (/audio), whose yt-dlp resolve runs on the VPS -- and
    /// YouTube bot-walls that datacenter IP ("Sign in to confirm
    /// you're not a bot"), so every /audio answered 502 and every
    /// download sat at Preparing 0% then failed, while the same song
    /// played fine phone-first (International Collector, 2026-12-19:
    /// 112 /audio 502s, zero successes). The proxy stays as fallback
    /// when on-device resolve returns nil. Each retry re-resolves, so
    /// an expired signed URL never poisons the next attempt; resume
    /// data is only reused for a transfer this process paused, and is
    /// dropped on 403/410/416/502 (see didFinishDownloadingTo).
    private func startTask(videoId: String, track: Track, resumeData: Data?) {
        // Mark downloading synchronously so pump() cannot start this
        // song twice while the resolve below is in flight.
        if var existing = items[videoId] {
            existing.state = .downloading(existing.state.progress)
            if existing.thumbnail == nil { existing.thumbnail = track.thumbnail }
            items[videoId] = existing
        } else {
            items[videoId] = Item(videoId: videoId, trackId: track.id, title: track.title, artist: track.artist,
                                  bytes: 0, durationMs: track.durationMs, thumbnail: track.thumbnail,
                                  order: nextOrder, state: .downloading(0))
            nextOrder += 1
        }
        save()
        lastProgressAt[videoId] = Date()
        let token = UUID()
        resolving[videoId] = token
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.resolving[videoId] == token { self.resolving[videoId] = nil } }
            // A retry must not replay the route that just failed:
            // evict the resolver cache (possibly playback's shared,
            // IP-stale URL) and, when no bytes landed yet, drop
            // resume data so this attempt re-resolves fresh.
            let quality = UserDefaults.standard.string(forKey: "downloadQuality") ?? "high"
            let isRetry = (self.retryAttempts[videoId] ?? 0) > 0
            if isRetry { OnDeviceResolver.evict(videoId: videoId, quality: quality) }
            let usableResume = (isRetry && (self.items[videoId]?.state.progress ?? 0) == 0)
                ? nil : resumeData
            if usableResume == nil, resumeData != nil { Self.clearResumeData(videoId) }
            let task: URLSessionDownloadTask
            if let resumeData = usableResume {
                task = self.session.downloadTask(withResumeData: resumeData)
            } else {
                let q = quality
                if let direct = await OnDeviceResolver.resolve(videoId: videoId, quality: q, title: track.title, artist: track.artist, durationSec: (track.durationMs ?? 0) / 1000) {
                    var request = URLRequest(url: direct.url)
                    for (k, v) in direct.headers { request.setValue(v, forHTTPHeaderField: k) }
                    request.timeoutInterval = 45
                    task = self.session.downloadTask(with: request)
                } else {
                    guard let url = API.audioURL(videoId: videoId, quality: q) else {
                        self.finish(videoId: videoId, moved: false,
                                    failure: "Download failed — tap to retry.", task: nil)
                        return
                    }
                    API.shared.prepare(videoId: videoId, download: true)
                    var request = URLRequest(url: url)
                    request.setValue("bytes=0-", forHTTPHeaderField: "Range")
                    request.timeoutInterval = 45
                    task = self.session.downloadTask(with: request)
                }
            }
            // Paused/cancelled/replaced while resolving: do not start
            // a transfer nobody asked for any more.
            guard let item = self.items[videoId], case .downloading = item.state,
                  self.resolving[videoId] == token,
                  self.tasks[videoId] == nil, !self.pausing.contains(videoId) else { return }
            task.taskDescription = videoId
            self.tasks[videoId] = task
            self.lastProgressAt[videoId] = Date()
            task.resume()
            self.startWatchdog(videoId: videoId, task: task)
        }
    }


    /// Stall watchdog: a cold resolve can leave the transfer with no
    /// response and no error indefinitely (background session +
    /// waitsForConnectivity), which showed as Downloading 0% forever
    /// and held its queue slot hostage. No bytes for 60s -> cancel;
    /// didCompleteWithError then runs the existing bounded retry
    /// (resume data kept). Re-attached transfers (relaunch / BG wake)
    /// get a watchdog too -- before build 119 they had none, so one
    /// wedged background transfer blocked the queue for good.
    private func startWatchdog(videoId: String, task: URLSessionDownloadTask) {
        Task { @MainActor [weak self] in
            while true {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard let self, let live = self.tasks[videoId], live === task,
                      let item = self.items[videoId], case .downloading = item.state else { return }
                if Date().timeIntervalSince(self.lastProgressAt[videoId] ?? Date()) > 60 {
                    // 60s, not 25s: on 3G with the same song
                    // playing, a healthy transfer can take >25s
                    // to first byte; the old watchdog killed it,
                    // saved resume data for the same request, and
                    // every retry stalled the same way (Oasis
                    // Queued 0% -> Failed, 2026-12-19).
                    self.watchdogLock.withLock { _ = self.watchdogCancelled.insert(videoId) }
                    if (self.items[videoId]?.state.progress ?? 0) == 0 {
                        Self.clearResumeData(videoId)
                    }
                    let q = UserDefaults.standard.string(forKey: "downloadQuality") ?? "high"
                    OnDeviceResolver.evict(videoId: videoId, quality: q)
                    task.cancel()
                    return
                }
            }
        }
    }

    /// Re-attach to transfers that outlived the app, and re-queue
    /// the ones iOS dropped. Runs at launch and when iOS wakes the
    /// app for background events. A dropped transfer is NOT marked
    /// failed any more: it rejoins the queue and resumes from its
    /// resume data when it has some, or restarts cleanly when it has
    /// none -- reopening the app finishes the downloads the user
    /// asked for. Paused stays paused (an explicit hold, and a
    /// global pause, survive relaunch); failed stays failed until
    /// the user retries it.
    func reconcile() {
        session.getAllTasks { [weak self] all in
            Task { @MainActor in
                guard let self else { return }
                var live: [String: URLSessionDownloadTask] = [:]
                for task in all {
                    guard let task = task as? URLSessionDownloadTask,
                          let videoId = task.taskDescription, !videoId.isEmpty else { continue }
                    // Only a running/suspended transfer is live; a
                    // completed one must not hold a queue slot.
                    guard task.state == .running || task.state == .suspended else { continue }
                    // A paused/cancelled song's dying task must not
                    // resurrect it as downloading.
                    if self.pausing.contains(videoId) { continue }
                    if let item = self.items[videoId], case .paused = item.state { continue }
                    live[videoId] = task
                    if self.tasks[videoId] !== task {
                        // Newly re-attached: it needs the stall
                        // watchdog and a fresh progress clock, or a
                        // no-bytes transfer wedges its slot forever.
                        self.lastProgressAt[videoId] = Date()
                        self.startWatchdog(videoId: videoId, task: task)
                    }
                    self.tasks[videoId] = task
                    if task.state == .suspended { task.resume() }
                    if var item = self.items[videoId] {
                        if item.state != .done {
                            item.state = .downloading(item.state.progress)
                            self.items[videoId] = item
                        }
                    } else {
                        self.items[videoId] = Item(videoId: videoId, title: videoId, artist: "",
                                                   bytes: 0, durationMs: nil,
                                                   order: self.nextOrder, state: .downloading(0))
                        self.nextOrder += 1
                    }
                }
                for (videoId, var item) in self.items {
                    // Downloading on paper but no live task: iOS
                    // dropped it while the app was away, or the task
                    // entry is a completed husk. Back to the queue --
                    // a dead entry must never keep the row (and its
                    // slot) wedged in Downloading.
                    guard case .downloading = item.state,
                          live[videoId] == nil else { continue }
                    if let stale = self.tasks[videoId], stale.state == .running {
                        continue // started this process, snapshot raced it
                    }
                    self.tasks[videoId] = nil
                    item.state = .queued
                    self.items[videoId] = item
                }
                self.reconciled = true
                self.save()
                self.pump()
            }
        }
    }

    // MARK: - Background session delegate

    /// Progress. Background sessions have no completion-handler tasks
    /// and no KVO progress object to keep, so this is the progress UI.
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                                totalBytesExpectedToWrite: Int64) {
        guard let videoId = downloadTask.taskDescription, !videoId.isEmpty else { return }
        // Cold proxy streams are chunked (no Content-Length), so
        // totalBytesExpectedToWrite is -1 and progress stayed 0 =
        // "Preparing download…" forever while bytes flowed, and the
        // stall watchdog never fired because bytes kept arriving.
        // Estimate from catalogue duration (~160kbps AAC) instead.
        let value: Double
        if totalBytesExpectedToWrite > 0 {
            value = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        } else if totalBytesWritten > 0 {
            value = max(0.01, min(0.99, Double(totalBytesWritten) / 3_500_000))
        } else { value = 0 }
        Task { @MainActor in
            DownloadStore.shared.progress(videoId, value, bytes: totalBytesWritten, task: downloadTask)
        }
    }

    /// The transfer finished: move the file into place now -- the temp
    /// file is deleted as soon as this returns.
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        guard let videoId = downloadTask.taskDescription, !videoId.isEmpty else { return }
        // Error bodies (400/502 JSON) must never be saved as audio:
        // that gave 4 "downloaded" songs, 0 MB, none playable.
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        let size = (try? FileManager.default.attributesOfItem(atPath: location.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard (status == 200 || status == 206), size > 100_000 else {
            // 403/410 = expired signed URL, 416 = resume past the end,
            // 502 = proxy bot-wall error body: resume data pointing at
            // any of these can never succeed, so the retry must
            // re-resolve fresh instead of resuming the dead request.
            if status == 403 || status == 410 || status == 416 || status == 502 {
                Self.clearResumeData(videoId)
                // And evict the cached URL, or the retry resolves
                // straight back to the refused link (Android has
                // evicted on 403/410 since 0.4.2; iOS never did).
                let q = UserDefaults.standard.string(forKey: "downloadQuality") ?? "high"
                OnDeviceResolver.evict(videoId: videoId, quality: q)
            }
            Task { @MainActor in DownloadStore.shared.finish(videoId: videoId, moved: false, failure: "Download failed — tap to retry.", task: downloadTask) }
            return
        }
        let destination = Self.destination(videoId)
        var moved = false
        try? FileManager.default.removeItem(at: destination)
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            moved = FileManager.default.fileExists(atPath: destination.path)
        } catch {
            moved = false
        }
        Self.clearResumeData(videoId)
        let finished = moved
        Task { @MainActor in
            DownloadStore.shared.finish(videoId: videoId, moved: finished,
                                        failure: finished ? nil : "Could not save the file.",
                                        task: downloadTask)
        }
    }

    /// A transfer ended, with or without an error. With an error, keep
    /// the resume data so the next attempt continues where this one
    /// stopped instead of starting from zero.
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                                didCompleteWithError error: Error?) {
        guard let videoId = task.taskDescription, !videoId.isEmpty else { return }
        guard let error else { return }
        let wasWatchdog = DownloadStore.shared.consumeWatchdogCancel(videoId)
        if !wasWatchdog,
           let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            Self.saveResumeData(data, videoId: videoId)
        }
        let message = error.localizedDescription
        Task { @MainActor in
            DownloadStore.shared.finish(videoId: videoId, moved: false, failure: message,
                                        task: task as? URLSessionDownloadTask)
        }
    }

    private func progress(_ videoId: String, _ value: Double, bytes: Int64,
                          task: URLSessionDownloadTask) {
        // A cancelled/paused transfer's late callbacks must not move
        // the row (or the stall clock) of its replacement.
        if let current = tasks[videoId], current !== task { return }
        if pausing.contains(videoId) { return }
        guard var item = items[videoId] else { return }
        // Only a downloading row moves: a replaced transfer's late
        // progress must not flip its queued replacement to
        // Downloading with no task behind it (another wedge).
        guard case .downloading = item.state else { return }
        lastProgressAt[videoId] = Date()
        item.bytes = bytes
        item.state = .downloading(min(0.99, max(0, value)))
        items[videoId] = item
    }

    private func finish(videoId: String, moved: Bool, failure: String?,
                        task: URLSessionDownloadTask?) {
        // Stale callback from a replaced transfer (cancel + re-download
        // of the same song): it must not clear the live task's slot or
        // fail the new attempt. A nil slot is the relaunch case, where
        // the delegate fires before reconcile re-attaches.
        if let task, let current = tasks[videoId], current !== task { return }
        tasks[videoId] = nil
        // The user paused it: the cancel error is expected, not a
        // failure, and must not auto-retry behind their back.
        if pausing.remove(videoId) != nil { pump(); return }
        guard let existing = items[videoId] else { pump(); return }
        // A stale failure for a row that is no longer downloading
        // (cancel + re-download queued it again) must not burn a
        // retry attempt or push the new attempt into backoff.
        if !moved {
            switch existing.state {
            case .queued, .failed, .done:
                pump(); return
            case .downloading, .paused:
                break
            }
        }
        if case .paused = existing.state {
            // A transfer that finished anyway (pause raced the last
            // bytes, or finished while the app was away): the file
            // is on disk, so it is done, not paused.
            if moved, isDownloaded(videoId) {
                var done = existing
                done.state = .done
                items[videoId] = done
                save()
            }
            pump(); return
        }
        if !moved {
            let attempt = (retryAttempts[videoId] ?? 0) + 1
            if attempt <= 3 {
                // Back into the queue with backoff, not straight into
                // a transfer: the retry obeys the concurrency cap and
                // a global pause like everything else.
                retryAttempts[videoId] = attempt
                var retrying = existing
                retrying.state = .queued
                items[videoId] = retrying
                let delay = [2.0, 5.0, 10.0][attempt - 1]
                retryAfter[videoId] = Date().addingTimeInterval(delay)
                save()
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
                    self?.pump()
                }
                pump()
                return
            }
            retryAttempts[videoId] = nil
            retryAfter[videoId] = nil
        } else {
            retryAttempts[videoId] = nil
            retryAfter[videoId] = nil
        }
        var item = existing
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
        pump()
    }

    /// Cancel a queued/paused/failed/downloading song outright: the
    /// row, the partial transfer and its resume data all go, and the
    /// freed slot starts the next queued song. (Pause is the
    /// keep-my-bytes version.) Done songs are deleted with remove().
    func cancel(_ videoId: String) {
        if let item = items[videoId], case .done = item.state { return }
        if let task = tasks[videoId] {
            tasks[videoId] = nil
            task.cancel()
        }
        pausing.remove(videoId)
        resolving[videoId] = nil
        retryAttempts[videoId] = nil
        retryAfter[videoId] = nil
        Self.clearResumeData(videoId)
        items[videoId] = nil
        save()
        pump()
    }

    /// Delete a downloaded song (or cancel one still in flight).
    func remove(_ videoId: String) {
        if let task = tasks[videoId] {
            tasks[videoId] = nil
            task.cancel()
        }
        pausing.remove(videoId)
        resolving[videoId] = nil
        retryAttempts[videoId] = nil
        retryAfter[videoId] = nil
        Self.clearResumeData(videoId)
        try? FileManager.default.removeItem(at: Self.destination(videoId))
        items[videoId] = nil
        save()
        pump()
    }

    func removeAll() {
        for (_, task) in tasks { task.cancel() }
        tasks.removeAll()
        pausing.removeAll()
        retryAttempts.removeAll()
        retryAfter.removeAll()
        setQueuePaused(false)
        items.removeAll()
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        save()
    }

    // MARK: - Index

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let stored = try? JSONDecoder().decode([Stored].self, from: data) else {
            loadPending()
            return
        }
        for row in stored {
            let url = directory.appendingPathComponent(Self.filename(row.video_id))
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let sz = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            if sz <= 100_000 { try? FileManager.default.removeItem(at: url); continue }
            // Trust the file on disk, not the stored count: an index saved
            // mid-download (or a finish that read 0) shows "0 MB" for a
            // file that is really there.
            let diskBytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? row.bytes
            items[row.video_id] = Item(videoId: row.video_id, trackId: row.track_id, title: row.title,
                                       artist: row.artist, bytes: diskBytes,
                                       durationMs: row.durationMs, thumbnail: row.thumbnail,
                                       order: row.order ?? 0, state: .done)
            nextOrder = max(nextOrder, (row.order ?? 0) + 1)
        }
        loadPending()
    }

    /// The queue as it was when the app last went away: queued,
    /// downloading, paused and failed songs all come back, in order.
    /// Downloading rows are re-queued by reconcile if iOS dropped
    /// their transfer, or re-attached if it kept running. Rows from
    /// before the queue existed have no state and were in flight.
    private func loadPending() {
        guard let data = try? Data(contentsOf: pendingURL),
              let stored = try? JSONDecoder().decode([Stored].self, from: data) else { return }
        for row in stored where items[row.video_id] == nil {
            // Already on disk (finished while away, index not yet
            // rewritten): it is done, not pending.
            if localURL(row.video_id) != nil {
                items[row.video_id] = Item(videoId: row.video_id, trackId: row.track_id, title: row.title,
                                           artist: row.artist, bytes: row.bytes,
                                           durationMs: row.durationMs, thumbnail: row.thumbnail,
                                           order: row.order ?? nextOrder, state: .done)
                nextOrder = max(nextOrder, (row.order ?? 0) + 1)
                continue
            }
            let state: State
            switch row.state {
            case "queued": state = .queued
            case "paused": state = .paused(row.progress ?? 0)
            case "failed": state = .failed(row.error ?? "Download failed — tap to retry.")
            default: state = .downloading(row.progress ?? 0)
            }
            items[row.video_id] = Item(videoId: row.video_id, trackId: row.track_id, title: row.title,
                                       artist: row.artist, bytes: row.bytes,
                                       durationMs: row.durationMs, thumbnail: row.thumbnail,
                                       order: row.order ?? nextOrder, state: state)
            nextOrder = max(nextOrder, (row.order ?? 0) + 1)
        }
    }

    private func save() {
        let rows = downloaded.map {
            Stored(video_id: $0.videoId, title: $0.title, artist: $0.artist, bytes: $0.bytes,
                   durationMs: $0.durationMs, track_id: $0.trackId,
                   thumbnail: $0.thumbnail, order: $0.order,
                   state: nil, progress: nil, error: nil)
        }
        guard let data = try? JSONEncoder().encode(rows) else { return }
        try? data.write(to: indexURL, options: .atomic)
        // The whole queue persists, not just in-flight transfers:
        // queued/paused/failed songs survive a relaunch too.
        let pending = pendingItems.map { item -> Stored in
            let state: String
            var error: String?
            switch item.state {
            case .queued: state = "queued"
            case .downloading: state = "downloading"
            case .paused: state = "paused"
            case .failed(let message): state = "failed"; error = message
            case .done: state = "done"
            }
            return Stored(video_id: item.videoId, title: item.title, artist: item.artist,
                          bytes: item.bytes, durationMs: item.durationMs,
                          track_id: item.trackId, thumbnail: item.thumbnail,
                          order: item.order, state: state,
                          progress: item.state.progress, error: error)
        }
        guard let pendingData = try? JSONEncoder().encode(pending) else { return }
        try? pendingData.write(to: pendingURL, options: .atomic)
    }
}
