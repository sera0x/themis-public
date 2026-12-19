import SwiftUI
import Network

/// Posted when the system Low Data Mode state (NWPath.isConstrained)
/// changes, so Player can stop animated art at once without a restart.
extension Notification.Name {
    static let themisLowDataModeChanged = Notification.Name("themis.lowDataModeChanged")
    /// Posted when the Audio quality setting changes, so Player can
    /// re-run the motion load on the track already playing (1.17dp).
    static let themisDataSaverChanged = Notification.Name("themis.dataSaverChanged")
    /// Posted when the app's own Low Data toggle flips, so Player can
    /// re-run the motion load (1.17dr MotionGate -- before this the
    /// toggle had no observer, so flipping it did nothing until the
    /// next song).
    static let themisLowDataChanged = Notification.Name("themis.lowDataChanged")
    /// Posted on the offline -> online transition only, so playback
    /// and downloads that gave up while offline can resume by
    /// themselves instead of waiting for a Next/Previous tap.
    static let themisConnectivityRestored = Notification.Name("themis.connectivityRestored")
}

/// Reachability, so the app can stop retrying a dead connection and
/// show the downloads instead.
@MainActor
@Observable
final class Connectivity {
    static let shared = Connectivity()
    var isOffline = false
    /// True on cellular / personal hotspot (a metered connection). Auto
    /// audio quality uses this to pick the data-saver stream.
    var isExpensive = false
    /// iOS system Low Data Mode (Settings -> Mobile Data -> Low Data
    /// Mode), from NWPath.isConstrained. This is the SYSTEM switch --
    /// not the app's own manual themis.lowData toggle (Player.lowDataOn).
    /// Player gates animated art on this, live.
    var isConstrained = false
    private let monitor = NWPathMonitor()
    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                let wasOffline = self?.isOffline ?? false
                self?.isOffline = path.status != .satisfied
                if wasOffline, path.status == .satisfied {
                    NotificationCenter.default.post(
                        name: .themisConnectivityRestored, object: nil)
                }
                self?.isExpensive = path.isExpensive
                if self?.isConstrained != path.isConstrained {
                    self?.isConstrained = path.isConstrained
                    NotificationCenter.default.post(name: .themisLowDataModeChanged, object: nil)
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "themis.connectivity"))
    }
}

/// The downloaded songs, as a playlist: playable from the local file,
/// no network needed. Shown from the Library card and from the offline
/// banner. Above the finished songs sits the queue itself --
/// downloading, queued, paused and failed -- each with its own
/// pause/resume/retry/cancel, plus the storage the downloads take.
struct DownloadsView: View {
    @State private var downloads = DownloadStore.shared
    @State private var player = Player.shared
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private var tracks: [Track] {
        downloads.downloaded.map { item in
            Track(id: item.trackId ?? item.videoId, videoId: item.videoId, title: item.title,
                  artist: item.artist, album: nil, durationMs: item.durationMs,
                  thumbnail: item.thumbnail, thumbnailHD: item.thumbnail, reason: nil)
        }
    }

    private var filteredTracks: [Track] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return tracks }
        return tracks.filter {
            $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if tracks.isEmpty && downloads.pendingItems.isEmpty {
                    VStack(spacing: 12) {
                        WebIcon(name: .download_outline, size: 44)
                            .foregroundStyle(Theme.dim)
                        Text("No downloads yet")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text("Download a song from its … menu and it will be here, ready when you have no internet.")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.dim)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        if !downloads.pendingItems.isEmpty {
                            Section(header: queueHeader) {
                                ForEach(downloads.pendingItems) { item in
                                    pendingRow(item)
                                }
                            }
                        }
                        Section(header: Text("\(tracks.count) song\(tracks.count == 1 ? "" : "s") on this iPhone · \(downloads.sizeText(downloads.totalBytes))")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.dim)) {
                            ForEach(Array(filteredTracks.enumerated()), id: \.element.id) { offset, track in
                                Button {
                                    player.play(filteredTracks, startAt: offset)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 12) {
                                        Text(track.title)
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(Theme.text)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(track.artist)
                                            .font(.system(size: 13))
                                            .foregroundStyle(Theme.dim)
                                            .lineLimit(1)
                                        WebIcon(name: .download_outline, size: 16)
                                            .foregroundStyle(Theme.dim)
                                    }
                                }
                                .buttonStyle(PlainHit())
                                .trackMenu(track)
                            }
                            .onDelete { indexSet in
                                // filteredTracks, not tracks: deleting
                                // from a search result used to remove
                                // a different song than the one shown.
                                for idx in indexSet { downloads.remove(filteredTracks[idx].videoId ?? "") }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .screenBackground()
            .navigationTitle("Downloads")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search downloads")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { dismiss() } label: {
                        WebIcon(name: .chevron_back, size: 20)
                            .foregroundStyle(Theme.text)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(Color.white.opacity(0.06)))
                            .overlay(Circle().stroke(Theme.glassLine, lineWidth: 1))
                    }
                    .buttonStyle(PressScale(scale: 0.9))
                    .accessibilityLabel("Back")
                }
                if downloads.hasPending {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            if downloads.queuePaused { downloads.resumeAll() }
                            else { downloads.pauseAll() }
                        } label: {
                            Text(downloads.queuePaused ? "Resume all" : "Pause all")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.text)
                        }
                        .buttonStyle(PlainHit())
                    }
                }
            }
            .navigationBarBackButtonHidden(true)
        }
        // Opening Downloads advances a stalled queue (backoff elapsed
        // while away, dropped transfer) without a tap.
        .onAppear { downloads.nudgeQueue() }
    }

    private var queueHeader: some View {
        HStack {
            Text(queueSummary)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.dim)
            Spacer()
            if downloads.hasPending {
                Text("\(Int(downloads.queueProgress * 100))%")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.dim)
            }
        }
    }

    private var queueSummary: String {
        var parts: [String] = []
        if downloads.activeCount > 0 { parts.append("\(downloads.activeCount) downloading") }
        if downloads.queuedCount > 0 { parts.append("\(downloads.queuedCount) queued") }
        if downloads.pausedCount > 0 { parts.append("\(downloads.pausedCount) paused") }
        if !downloads.failedItems.isEmpty { parts.append("\(downloads.failedItems.count) failed") }
        return parts.joined(separator: " · ")
    }

    private func statusText(_ item: DownloadStore.Item) -> String {
        switch item.state {
        case .downloading(let p):
            return p > 0 ? "Downloading… \(Int(p * 100))%" : "Preparing download…"
        case .queued:
            return downloads.queuePaused ? "Queued — downloads paused" : "Queued"
        case .paused(let p):
            return p > 0 ? "Paused at \(Int(p * 100))%" : "Paused"
        case .failed(let message):
            return message
        case .done:
            return "Downloaded"
        }
    }

    private func pendingRow(_ item: DownloadStore.Item) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text("\(item.artist) · \(statusText(item))")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
                if item.state.isPending {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.12))
                            Capsule().fill(Color.white.opacity(0.85))
                                .frame(width: geo.size.width * item.state.progress)
                        }
                    }
                    .frame(height: 3)
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            switch item.state {
            case .downloading, .queued:
                iconButton(.pause, "Pause \(item.title)") { downloads.pause(item.videoId) }
            case .paused:
                iconButton(.play, "Resume \(item.title)") { downloads.resume(item.videoId) }
            case .failed:
                iconButton(.sync, "Retry \(item.title)") { downloads.retry(item.videoId) }
            case .done:
                EmptyView()
            }
            iconButton(.close, "Cancel \(item.title)") { downloads.cancel(item.videoId) }
        }
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) { downloads.cancel(item.videoId) } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func iconButton(_ icon: WebIconName, _ label: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            WebIcon(name: icon, size: 16)
                .foregroundStyle(Theme.text)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.white.opacity(0.06)))
                .overlay(Circle().stroke(Theme.glassLine, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(PressScale(scale: 0.9))
        .accessibilityLabel(label)
    }
}

/// The global download queue pill (Inkmic pattern): wherever you are
/// in the app, active downloads show as one small pill above the tab
/// bar with overall progress and a pause/resume for the whole queue.
/// Tapping the pill opens Downloads. Hidden when nothing is pending;
/// failed-only queues show too, so a failure is never silent -- but
/// only briefly: the failed-only pill auto-dismisses after 8s and
/// swipes down/away or taps X to clear (Excel 2026-12-19, it never
/// left). Failed rows stay in Downloads for retry either way.
struct DownloadQueuePill: View {
    @State private var downloads = DownloadStore.shared
    @State private var dragOffset: CGSize = .zero
    var onOpen: () -> Void

    private var failedOnly: Bool {
        !downloads.hasPending && !downloads.failedItems.isEmpty
    }

    var body: some View {
        if downloads.pillVisible {
            HStack(spacing: 10) {
                Button(action: onOpen) {
                    HStack(spacing: 8) {
                        WebIcon(name: .download_outline, size: 15)
                            .foregroundStyle(Theme.text)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(summary)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                            if downloads.hasPending {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.white.opacity(0.15))
                                        Capsule().fill(Color.white.opacity(0.9))
                                            .frame(width: geo.size.width * downloads.queueProgress)
                                    }
                                }
                                .frame(width: 110, height: 3)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
                .accessibilityLabel("Open downloads")

                if downloads.hasPending {
                    Button {
                        Haptics.light()
                        if downloads.queuePaused || downloads.activeCount == 0 {
                            downloads.resumeAll()
                        } else {
                            downloads.pauseAll()
                        }
                    } label: {
                        WebIcon(name: (downloads.queuePaused || downloads.activeCount == 0) ? .play : .pause,
                                size: 15)
                            .foregroundStyle(Theme.text)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(PressScale(scale: 0.9))
                    .accessibilityLabel(downloads.queuePaused ? "Resume downloads" : "Pause downloads")
                }

                if failedOnly {
                    Button {
                        Haptics.light()
                        withAnimation(.easeOut(duration: 0.25)) {
                            downloads.dismissFailedPill()
                        }
                    } label: {
                        WebIcon(name: .close, size: 14)
                            .foregroundStyle(Theme.text)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(PressScale(scale: 0.9))
                    .accessibilityLabel("Dismiss download failed")
                    .accessibilityIdentifier("download-pill-dismiss")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .liquidGlass(Capsule())
            .modifier(PrismWarpGlass(shape: Capsule(), wash: false))
            .overlay { if !Theme.glass { Capsule().stroke(.white.opacity(0.15), lineWidth: 0.5) } }
            .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
            .offset(dragOffset)
            .opacity(1 - min(abs(dragOffset.width) + max(dragOffset.height, 0), 120) / 160)
            .gesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        guard failedOnly else { return }
                        dragOffset = value.translation
                    }
                    .onEnded { value in
                        guard failedOnly else { return }
                        let t = value.translation
                        if t.height > 36 || abs(t.width) > 64 {
                            withAnimation(.easeOut(duration: 0.25)) {
                                downloads.dismissFailedPill()
                            }
                        }
                        withAnimation(.spring(duration: 0.3)) {
                            dragOffset = .zero
                        }
                    }
            )
            .task(id: downloads.failedSignature + (downloads.hasPending ? "|pending" : "|failed")) {
                // Auto-dismiss: a failure gets 8 seconds of pill,
                // not a permanent seat above the tab bar. Keyed to
                // the failed set, so a new failure restarts it.
                guard failedOnly else { return }
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled, failedOnly else { return }
                withAnimation(.easeOut(duration: 0.35)) {
                    downloads.dismissFailedPill()
                }
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var summary: String {
        if !downloads.hasPending {
            let n = downloads.failedItems.count
            return "\(n) download\(n == 1 ? "" : "s") failed — tap to retry"
        }
        if downloads.queuePaused {
            return "Downloads paused · \(downloads.pausedCount + downloads.queuedCount) waiting"
        }
        var parts: [String] = []
        if downloads.activeCount > 0 { parts.append("Downloading \(downloads.activeCount)") }
        if downloads.queuedCount > 0 { parts.append("\(downloads.queuedCount) queued") }
        if downloads.pausedCount > 0 { parts.append("\(downloads.pausedCount) paused") }
        return parts.joined(separator: " · ") + " · \(Int(downloads.queueProgress * 100))%"
    }
}
