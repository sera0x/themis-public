import AVFoundation
import MediaPlayer
import Observation
import UIKit

/// The playback engine. One AVPlayer, a queue of tracks, the now playing
/// entry the lock screen reads, and the remote commands it sends back.
///
/// This is the whole reason for a native build: audio comes out of AVPlayer
/// under an explicit `.playback` session, so it keeps running when the app is
/// backgrounded or the screen is locked, which a WKWebView cannot promise.
@MainActor
@Observable
final class Player {
    static let shared = Player()

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var itemEndObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?
    private var artworkToken = 0
    private var motionToken = 0
    private var tickCounter = 0

    private(set) var queue: [Track] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    private(set) var isLoading = false
    private(set) var lastError: String?
    var position: Double = 0
    var duration: Double = 0

    var current: Track? { queue.indices.contains(index) ? queue[index] : nil }
    var hasTrack: Bool { current != nil }
    var progress: Double {
        guard duration > 1 else { return 0 }
        return min(1, max(0, position / duration))
    }

    private init() {
        player.automaticallyWaitsToMinimizeStalling = true
        activateSession()
        registerRemoteCommands()
        itemEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                guard let self,
                      let item = note.object as? AVPlayerItem,
                      item === self.player.currentItem else { return }
                self.advanceAfterEnd()
            }
        }
        failureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: nil, queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                guard let self,
                      let item = note.object as? AVPlayerItem,
                      item === self.player.currentItem else { return }
                self.lastError = "This track would not play"
                self.isPlaying = false
                self.isLoading = false
            }
        }
    }

    // MARK: - Session

    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
    }

    // MARK: - Queue

    func play(_ tracks: [Track], startAt start: Int = 0) {
        let playable = tracks.filter { $0.isPlayable }
        guard !playable.isEmpty else { return }
        queue = playable
        let wanted = current?.id
        index = min(max(0, start), playable.count - 1)
        if let wanted, playable[index].id == wanted, player.currentItem != nil {
            resume()
            return
        }
        loadCurrent(autoplay: true)
    }

    func playSingle(_ track: Track) {
        play([track], startAt: 0)
    }

    func toggle() {
        isPlaying ? pause() : resume()
    }

    func pause() {
        player.pause()
        isPlaying = false
        publishNowPlaying()
    }

    func resume() {
        guard player.currentItem != nil else { return }
        activateSession()
        player.play()
        isPlaying = true
        isLoading = player.timeControlStatus != .playing
        publishNowPlaying()
    }

    func next() {
        guard index + 1 < queue.count else {
            pause()
            return
        }
        index += 1
        loadCurrent(autoplay: true)
    }

    func previous() {
        // Mid-track "previous" restarts the song, like every player people
        // already use; before three seconds it moves to the last track.
        if position > 3 {
            seek(0)
            return
        }
        guard index > 0 else {
            seek(0)
            return
        }
        index -= 1
        loadCurrent(autoplay: true)
    }

    func seek(_ seconds: Double) {
        let clamped = max(0, min(seconds, duration > 0 ? duration : seconds))
        position = clamped
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        publishNowPlaying()
    }

    func skip(to track: Track) {
        if let found = queue.firstIndex(where: { $0.id == track.id }) {
            index = found
            loadCurrent(autoplay: true)
        } else {
            queue.insert(track, at: min(index + 1, queue.count))
            index = min(index + 1, queue.count - 1)
            loadCurrent(autoplay: true)
        }
    }

    func enqueueNext(_ tracks: [Track]) {
        let fresh = tracks.filter { $0.isPlayable && !queue.contains($0) }
        guard !fresh.isEmpty else { return }
        let at = min(index + 1, queue.count)
        queue.insert(contentsOf: fresh, at: at)
    }

    private func loadCurrent(autoplay: Bool) {
        guard let track = current, let videoId = track.videoId,
              let url = API.audioURL(videoId: videoId) else { return }
        lastError = nil
        isLoading = true
        position = 0
        duration = Double(track.durationMs ?? 0) / 1000
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 3
        player.replaceCurrentItem(with: item)
        installTimeObserver()
        // The lock screen is filled in before the first byte arrives, so it is
        // never holding the previous song's sleeve under the new title.
        publishNowPlaying()
        loadArtwork(for: track)
        loadAnimatedArtwork(for: track)
        if autoplay {
            activateSession()
            player.play()
            isPlaying = true
        } else {
            isPlaying = false
            isLoading = false
        }
        // A cold track is a server-side yt-dlp resolve, so surface the wait
        // instead of pretending playback started.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self else { return }
            if self.player.timeControlStatus != .playing { self.isLoading = true }
        }
    }

    private func advanceAfterEnd() {
        if index + 1 < queue.count {
            index += 1
            loadCurrent(autoplay: true)
        } else {
            isPlaying = false
            position = duration
            publishNowPlaying()
        }
    }

    // MARK: - Clock

    private func installTimeObserver() {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                let seconds = time.seconds
                if seconds.isFinite { self.position = max(0, seconds) }
                let itemDuration = self.player.currentItem?.duration.seconds ?? 0
                if itemDuration.isFinite, itemDuration > 0 { self.duration = itemDuration }
                if self.player.timeControlStatus == .playing {
                    self.isPlaying = true
                    self.isLoading = false
                }
                self.tickCounter += 1
                if self.tickCounter % 8 == 0 { self.publishNowPlaying() }
            }
        }
    }

    // MARK: - Now playing

    private func publishNowPlaying() {
        guard let track = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyTitle] = track.title
        info[MPMediaItemPropertyArtist] = track.artist
        if let album = track.album, !album.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = index
        info[MPNowPlayingInfoPropertyPlaybackQueueCount] = queue.count
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        if #available(iOS 13.0, *) {
            MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        }
    }

    private func loadArtwork(for track: Track) {
        artworkToken += 1
        let token = artworkToken
        guard let url = track.artURL(size: 1200) else { return }
        Task { [weak self] in
            guard let image = await ImageStore.shared.image(for: url) else { return }
            guard let self, token == self.artworkToken else { return }
            var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }

    /// iOS 26 lets a third-party app hand the system a short video to animate
    /// the lock-screen artwork, and the server already proxies Apple's own
    /// animated covers. The video has to be a local file, so it is exported
    /// once per release and reused from the cache.
    private func loadAnimatedArtwork(for track: Track) {
        motionToken += 1
        let token = motionToken
        guard #available(iOS 26.0, *) else { return }
        guard let apiURL = API.motionArtURL(artist: track.artist, album: track.album ?? "") else { return }
        let key = "\(track.artist)|\(track.album ?? "")"
        Task { [weak self] in
            guard let payload = await MotionPayload.fetch(apiURL), payload.available,
                  let square = payload.square, let hls = square.hls else { return }
            guard let local = await AnimatedArtworkCache.shared.video(for: key, hls: hls) else { return }
            let preview = await ImageStore.shared.image(for: track.artURL(size: 1200))
            guard let self, token == self.motionToken, self.current?.id == track.id else { return }
            let artwork = MPMediaItemAnimatedArtwork(
                artworkID: key,
                previewImageRequestHandler: { _ in preview },
                videoAssetFileURLRequestHandler: { _ in local }
            )
            var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
            info["MPNowPlayingInfoProperty1x1AnimatedArtwork"] = artwork
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }

    // MARK: - Remote commands

    private func registerRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(event.positionTime) }
            return .success
        }
    }
}

// MARK: - Animated artwork support

struct MotionAsset: Codable {
    let hls: URL?
    let poster: URL?
}

struct MotionPayload: Codable {
    let available: Bool
    let square: MotionAsset?
    let tall: MotionAsset?

    static func fetch(_ url: URL) async -> MotionPayload? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true
        else { return nil }
        return try? JSONDecoder().decode(MotionPayload.self, from: data)
    }
}

/// Exports Apple's animated-cover HLS into a local mp4 once per release, since
/// the system only accepts a file URL for animated artwork.
final class AnimatedArtworkCache: @unchecked Sendable {
    static let shared = AnimatedArtworkCache()

    private let directory: URL
    private var inFlight: [String: Task<URL?, Never>] = [:]
    private let lock = NSLock()

    private init() {
        directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("motion", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func video(for key: String, hls: URL) async -> URL? {
        let name = Self.filename(key)
        let destination = directory.appendingPathComponent(name)

        lock.lock()
        if let running = inFlight[key] {
            lock.unlock()
            return await running.value
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            lock.unlock()
            return destination
        }
        let task = Task<URL?, Never> { [destination] in
            await Self.export(hls: hls, to: destination)
        }
        inFlight[key] = task
        lock.unlock()

        let result = await task.value
        lock.lock()
        inFlight[key] = nil
        lock.unlock()
        return result
    }

    private static func export(hls: URL, to destination: URL) async -> URL? {
        let asset = AVURLAsset(url: hls)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            return nil
        }
        try? FileManager.default.removeItem(at: destination)
        export.outputURL = destination
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = false
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously { continuation.resume() }
        }
        guard export.status == .completed else { return nil }
        return destination
    }

    private static func filename(_ key: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16) + ".mp4"
    }
}
