import SwiftUI

struct NowPlayingView: View {
    /// The morph namespace, and the close action. Both are nil when the
    /// player is opened from a pushed page (artist / playlist), where
    /// there is no mini player to morph from: then it falls back to the
    /// plain fullScreenCover behaviour and the environment dismiss.
    let namespace: Namespace.ID?
    let onClose: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var player = Player.shared

    init(namespace: Namespace.ID? = nil, onClose: (() -> Void)? = nil) {
        self.namespace = namespace
        self.onClose = onClose
    }

    /// Close the player: the overlay's action when one was given,
    /// otherwise the system dismiss for the pushed-page cover.
    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }
    @State private var wash: Color?
    @State private var scrubbing: Double?
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var library = LibraryState.shared
    @State private var downloads = DownloadStore.shared
    @State private var actions = ActionCenter.shared
    @StateObject private var share = ShareCenter.shared

    @ObservedObject private var visualizer = AudioVisualizer.shared

    private var track: Track? { player.current }


    var body: some View {
        ZStack {
            ArtworkWash(color: wash)
            VStack(spacing: 0) {
                topBar
                stage

                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track?.title ?? "Nothing playing")
                            .font(.system(size: 22, weight: .bold))
                            .tracking(-0.5)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Button {
                            if let name = track?.artist, !name.isEmpty {
                                // Open the artist the way Search does: on the
                                // Search tab's stack, with a back button and
                                // the mini player still visible. The sheet
                                // route had neither. Dismiss the player
                                // first, then push once it is gone.
                                let trimmed = name.split(separator: ",").first.map(String.init) ?? name
                                let clean = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
                                close()
                                Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 350_000_000)
                                    Navigation.shared.tab = .search
                                    Navigation.shared.searchPath.append(SearchRoute(artist: clean))
                                }
                            }
                        } label: {
                            HStack(spacing: 7) {
                                Text(track?.artist ?? "")
                                    .font(.system(size: 15))
                                    .foregroundStyle(Color.white.opacity(0.6))
                                    .lineLimit(1)
                                WebIcon(name: .chevron_forward, size: 11)
                                    .foregroundStyle(Theme.dim)
                            }
                        }
                        .buttonStyle(PlainHit())
                        .disabled(track?.artist.isEmpty ?? true)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 2) {
                        // Speed sits just above the like button, where the
                        // user asked for it, with a full 44pt tap target so
                        // it opens on the first tap.
                        Menu {
                            ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                                Button {
                                    player.setPlaybackRate(rate)
                                } label: {
                                    Text(rate == 1.0 ? "1x (Normal)" : "\(String(format: "%g", rate))x")
                                }
                            }
                        } label: {
                            Text("\(String(format: "%g", player.playbackRate))x")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(width: 44, height: 44)
                                .background(Color.white.opacity(0.14))
                                .clipShape(Capsule())
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Playback speed")
                    }
                    // Like: back in the title row, below the speed menu.
                    if let track {
                        Button {
                            Haptics.medium()
                            Task { await library.toggleLike(track) }
                        } label: {
                            WebIcon(name: library.isLiked(track) ? .heart : .heart_outline, size: 22)
                                .foregroundStyle(library.isLiked(track) ? .white : Color.white.opacity(0.55))
                                .frame(width: 44, height: 44)
                                .heartPop(library.isLiked(track))
                        }
                        .buttonStyle(PressScale())
                        .accessibilityLabel("Like")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 16)

                scrubber
                    .padding(.top, 14)

                controls
                    .padding(.top, 6)

                extraRow
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 14)
        }
        .screenBackground()
        .statusBarHidden(false)
        .overlay(alignment: .bottom) {
            if showQueue {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture { withAnimation { showQueue = false } }
                QueuePanel(onClose: { withAnimation { showQueue = false } })
            }
        }
        .overlay {
            // The ··· sheet. It used to live only in MainTabs, which sits
            // behind this full-screen player, so tapping ··· here did
            // nothing visible until the player was minimised.
            if let track = actions.track {
                ZStack(alignment: .bottom) {
                    Color.black.opacity(0.45)
                        .ignoresSafeArea()
                        .onTapGesture { actions.track = nil }
                    TrackActionSheet(track: track)
                        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .frame(maxHeight: UIScreen.main.bounds.height * 0.58)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay {
            // The in-app share preview page, above the player.
            if let preview = share.preview {
                SharePreviewView(preview: preview)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // The lyrics picker, above the share preview.
            if let picker = share.lyricsPicker {
                LyricsPickerView(data: picker)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }

        .onAppear {
            if player.presentLyrics { showLyrics = true; player.presentLyrics = false }
            if player.presentQueue { showQueue = true; player.presentQueue = false }
        }
        .task { await library.refresh() }
    }

    // Web .np-top at phone width (max-width:520px): the "Now playing"
    // label is hidden, so the row is just the four buttons. Each button is
    // a 40px glass circle (.np-icon): white .07 over blur(14px), hairline.
    private var topBar: some View {
        HStack(spacing: 0) {
            Button { close() } label: {
                WebIcon(name: .chevron_down, size: 22)
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .npCircle()
            }
            .buttonStyle(PlainHit())

            Spacer()
            // FlowMix is driving now: say so at the top, so after a
            // while of listening the player shows it is automixing.
            if player.isAutomixing {
                Text("Automixing")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.dim)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.10), in: Capsule())
            }
            Spacer()

            HStack(spacing: 10) {
                Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { showQueue.toggle() } } label: {
                    WebIcon(name: .list, size: 26)
                        .foregroundStyle(showQueue ? Theme.accent : .white)
                        .frame(width: 40, height: 40)
                        .npCircle()
                }
                .buttonStyle(PlainHit())
                .accessibilityLabel("Up next")

                Button {
                    if let track { ActionCenter.shared.present(track) }
                } label: {
                    WebIcon(name: .ellipsis_horizontal, size: 26)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .npCircle()
                }
                .buttonStyle(PressScale(scale: 0.88))
                .accessibilityLabel("More options")
            }
        }
    }

    // Web .np-art: width min(78vw, 312px).
    private var artSize: CGFloat { min(UIScreen.main.bounds.width * 0.78, 312) }

    // Web .np-stage: flex:1, the cover centred in the space between the top
    // bar and the titles — not pushed up against the top bar.
    private var stage: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            // The moving cover sits on the still, with a one-tap badge to
            // turn it off; the still is now a full 1280 px render.
            if showLyrics {
                // Web keeps lyrics inside the player sheet (np-lyrics),
                // not in a separate popup: the cover swaps for the words.
                LyricsPanel(track: track)
                    .frame(height: artSize)
                    .transition(.opacity)
            } else {
                NowPlayingArtwork(track: track, size: artSize, color: $wash)
                    .playerArtMorph(namespace: namespace)
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
                    .animation(.spring(response: 0.45, dampingFraction: 0.8), value: track?.id)
                    .gesture(
                        DragGesture(minimumDistance: 30)
                            .onEnded { g in
                                if g.translation.width < -60 { player.next() }
                                else if g.translation.width > 60 { player.previous() }
                                else if g.translation.height > 60 { close() }
                            }
                    )
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
    }

    /// The current track's download progress (0-1) while it is
    /// downloading, nil otherwise. Shown in the scrubber times row.
    private var downloadProgress: Double? {
        guard let vid = track?.videoId,
              let item = downloads.items[vid],
              case .downloading(let p) = item.state else { return nil }
        return p
    }

    private var scrubber: some View {
        let total = max(player.duration, 1)
        let value = scrubbing ?? player.position
        return VStack(spacing: 3) {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.16)).frame(height: 6)
                    Capsule().fill(Color.white)
                        .frame(width: max(0, min(1, value / total)) * width, height: 6)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 12, height: 12)
                        .opacity(scrubbing == nil ? 0 : 1)
                        .scaleEffect(scrubbing == nil ? 0.5 : 1.15)
                        .offset(x: max(0, min(1, value / total)) * width - 6)
                }
                .frame(height: 22)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            let ratio = min(1, max(0, gesture.location.x / width))
                            scrubbing = ratio * total
                        }
                        .onEnded { _ in
                            if let target = scrubbing { player.seek(target) }
                            scrubbing = nil
                        }
                )
            }
            .frame(height: 22)

            HStack {
                Text(TrackRow.clock(value))
                Spacer()
                // The download status lives here, between the two times.
                // The like is back in the title row, where it belongs.
                if let progress = downloadProgress {
                    Text("Downloading… \(Int(progress * 100))%")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.75))
                }
                Spacer()
                Text(TrackRow.clock(total))
            }
            .font(.system(size: 13, design: .monospaced))
            .foregroundStyle(Color.white.opacity(0.58))
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Button { player.toggleShuffle() } label: {
                ZStack(alignment: .bottom) {
                    WebIcon(name: .shuffle24, size: 26)
                        .foregroundStyle(.white)
                    if player.isShuffled { Circle().fill(.white).frame(width: 4, height: 4).offset(y: 8) }
                }
                .frame(width: 46, height: 46)
            }
            .buttonStyle(PressScale(scale: 0.9))
            .accessibilityLabel("Shuffle")
            Spacer()
            Button { player.previous() } label: {
                WebIcon(name: .play_back, size: 30)
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
            }
            .buttonStyle(PressScale(scale: 0.9))
            Spacer()
            Button { player.toggle() } label: {
                ZStack {
                    Circle().fill(Color.white).frame(width: 66, height: 66)
                    WebIcon(name: player.isPlaying ? .pause24 : .play24, size: 34)
                        .foregroundStyle(Color.black)
                }
                .scaleEffect(player.isPlaying ? 1.0 : 0.96)
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: player.isPlaying)
            }
            .buttonStyle(PressScale(scale: 0.9))
            Spacer()
            Button { player.next() } label: {
                WebIcon(name: .play_forward, size: 30)
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
            }
            .buttonStyle(PressScale(scale: 0.9))
            Spacer()
            Button { player.toggleRepeat() } label: {
                ZStack(alignment: .bottom) {
                    WebIcon(name: .repeat24, size: 26)
                        .foregroundStyle(.white)
                    if player.repeatMode == .one {
                        Text("1").font(.system(size: 7.5, weight: .bold)).foregroundStyle(.white).offset(y: 8)
                    } else if player.repeatMode == .all {
                        Circle().fill(.white).frame(width: 4, height: 4).offset(y: 8)
                    }
                }
                .frame(width: 46, height: 46)
            }
            .buttonStyle(PressScale(scale: 0.9))
            .accessibilityLabel("Repeat")
        }
        .tint(.white)
        .padding(.top, 10)
    }

    private var extraRow: some View {
        HStack {
            Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { showLyrics.toggle() } } label: {
                WebIcon(name: .lyrics24, size: 26)
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .npCircle()
            }
            .buttonStyle(PlainHit())
            .accessibilityLabel("Lyrics")
            Spacer()
            Button {
                if let track { ActionCenter.shared.present(track) }
            } label: {
                WebIcon(name: .share24, size: 26)
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .npCircle()
            }
            .buttonStyle(PlainHit())
            .accessibilityLabel("Share track")
        }
        .padding(.top, 8)
    }

    // Queue overlay, like the web's np-queue: "Up next" + count + Close,
    // the whole remaining queue, tap to play, drag to reorder (long-press
    // handle, like the web's "Press and hold to reorder"), swipe to remove.
    // (The old inline next-4 list had none of that.)
    private var upNext: some View { EmptyView() }
}

/// Drag reorder for the queue without edit mode, so the red minus
/// circles never appear. The row being dragged is held in state by onDrag.
struct QueuePanel: View {
    @State private var player = Player.shared
    var onClose: () -> Void

    var body: some View {
        let rest = Array(player.queue.dropFirst(player.index + 1))
        return VStack(alignment: .leading, spacing: 0) {
            // The song playing right now, at the top of the queue like
            // Apple Music's Up Next (the mod's layout). Tapping it does
            // nothing — it is already playing; the bars show that.
            if let now = player.current {
                HStack(spacing: 10) {
                    Artwork(url: now.artURL(size: 240))
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(now.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(now.artist)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.dim)
                            .lineLimit(1)
                    }
                    Spacer()
                    EqBars(color: Theme.accent)
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 10)
                Divider()
                    .background(Theme.dim.opacity(0.3))
                    .padding(.horizontal, 20)
            }
            HStack {
                Text("UP NEXT")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .tracking(1.7)
                    .foregroundStyle(Theme.text)
                Text("\(rest.count)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(Theme.dim)
                Spacer()
                Button("CLOSE") { onClose() }
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .tracking(1.2)
                    .foregroundStyle(Theme.dim)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 12)
            List {
                ForEach(Array(rest.enumerated()), id: \.element.id) { restIndex, track in
                    HStack(spacing: 10) {
                            Artwork(url: track.artURL(size: 240))
                                .frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(track.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(track.artist)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.dim)
                                    .lineLimit(1)
                            }
                            Spacer()
                            WebIcon(name: .reorder_three_outline, size: 18)
                                .foregroundStyle(Theme.dim)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .contentShape(Rectangle())
                    .onTapGesture { player.skip(to: track) }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 2, leading: 20, bottom: 2, trailing: 20))
                    // Swipe left to remove, the way Spotify does it — no red
                    // minus circles sitting on every row.
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            player.removeFromQueue(at: IndexSet([restIndex + player.index + 1]))
                        } label: {
                            Label {
                                Text("Remove")
                            } icon: {
                                WebIcon(name: .trash, size: 16)
                            }
                        }
                    }
                }
                // Native List reorder: long-press a row and drag it. The
                // List owns the drag preview, the insertion point and the
                // index math, so there is no duplicate ghost row and no
                // wrong song removed. (The custom drop delegate fired its
                // move with stale indices when the List re-rendered
                // mid-drag, which is how a drag deleted the wrong song.)
                // source / destination are indices into `rest` (Up Next);
                // the queue holds the current track first, so shift by
                // player.index + 1. moveQueue removes then inserts, which
                // matches onMove's destination (the index in the list
                // after the source rows are removed).
                .onMove { source, destination in
                    let from = IndexSet(source.map { $0 + player.index + 1 })
                    let to = destination + player.index + 1
                    player.moveQueue(from: from, to: to)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .frame(height: 260)
        }
        .background(Color(red: 0x0C / 255, green: 0x0A / 255, blue: 0x08 / 255), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Theme.glassLine, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.5), radius: 24, y: -6)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// Web .np-icon: 40px glass circle, white .07 over blur(14px), hairline.
private extension View {
    func npCircle() -> some View {
        self
            .background(.ultraThinMaterial, in: Circle())
            .background(Circle().fill(Color.white.opacity(0.07)))
            .overlay(Circle().stroke(Theme.glassLine, lineWidth: 1))
            .clipShape(Circle())
    }
}

/// Lyrics inside the player, like the web's np-lyrics: timed lines from
/// /lyrics (startMs/endMs), the line playing now highlighted and kept in
/// view, instead of a separate popup sheet.
struct LyricsPanel: View {
    let track: Track?
    @State private var player = Player.shared
    @State private var lines: [(start: Double, text: String)] = []
    @State private var plain: String? = nil
    @State private var loading = true

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if loading {
                        ProgressView().padding(.top, 120)
                    } else if lines.isEmpty {
                        Text(plain ?? "No lyrics for this one")
                            .font(.system(size: 16))
                            .foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                            let active = player.position >= line.start
                                && (i + 1 >= lines.count || player.position < lines[i + 1].start)
                            // Karaoke: one Text per line, words coloured by
                            // an AttributedString so the line wraps naturally
                            // and reads straight, line by line. The word being
                            // sung now is bold white; sung words are dimmed;
                            // upcoming words are mid-grey.
                            let lineEnd = i + 1 < lines.count ? lines[i + 1].start : (player.duration > 0 ? player.duration : line.start + 4)
                            Text(karaokeText(line: line.text, start: line.start, end: lineEnd, active: active))
                                .font(.system(size: active ? 19 : 16, weight: active ? .semibold : .regular))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(i)
                                .onChange(of: active) { _, now in
                                    if now { withAnimation { proxy.scrollTo(i, anchor: .center) } }
                                }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 12)
            }
        }
        .task(id: track?.id) { await load() }
    }

    /// Build one AttributedString for a lyric line, colouring each word
    /// by where the playhead is. The line spans start..end; each word gets
    /// a slice proportional to its length, so a long word holds its
    /// highlight longer than a short one. The server only sends line
    /// timing, so this is an approximation -- but it tracks the singing
    /// far better than a whole-line highlight, and a single Text wraps
    /// naturally so the lyrics read straight, line by line.
    private func karaokeText(line: String, start: Double, end: Double, active: Bool) -> AttributedString {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard !parts.isEmpty else { return AttributedString(line) }
        let span = max(0.1, end - start)
        let total = parts.reduce(0) { $0 + max(1, $1.count) }
        var result = AttributedString()
        var t = start
        for (i, w) in parts.enumerated() {
            let share = Double(max(1, w.count)) / Double(total) * span
            let wEnd = i + 1 == parts.count ? end : t + share
            var part = AttributedString(w + (i + 1 == parts.count ? "" : " "))
            let isCurrent = player.position >= t && player.position < wEnd
            let isSung = player.position >= wEnd
            if isCurrent {
                part.foregroundColor = Theme.text
                part.font = .system(size: active ? 19 : 16, weight: .bold)
            } else if isSung {
                part.foregroundColor = Theme.dim.opacity(0.6)
            } else {
                part.foregroundColor = active ? Theme.dim : Theme.dim
            }
            result.append(part)
            t = wEnd
        }
        return result
    }

    private func load() async {
        loading = true
        defer { loading = false }
        // Clear the previous song's words first: without this a failed or
        // empty fetch for the new track left the old lyrics on screen,
        // which is exactly the stuck-lyrics bug (only visible when the
        // lyrics page stays open across a track change).
        lines = []
        plain = nil
        guard let track, let vid = track.videoId else { plain = "No lyrics for this one"; return }
        // The web sends title + artist + duration with every lyrics request:
        // video_id alone makes the server answer empty for every song.
        // The plain text lives under "plain", not "lyrics" or "text".
        do {
            let payload = try await API.shared.lyrics(
                videoId: vid, title: track.title, artist: track.artist,
                durationMs: track.durationMs ?? 0)
            if payload.available, !payload.lines.isEmpty {
                lines = payload.lines
                    .filter { !$0.text.isEmpty }
                    .map { (start: $0.startMs / 1000, text: $0.text) }
                    .sorted { $0.start < $1.start }
            } else if let text = payload.plain, !text.isEmpty {
                plain = text
            }
        } catch {
            // A failed fetch stays a miss; the panel says so instead of spinning.
        }
        if lines.isEmpty, (plain ?? "").isEmpty { plain = "No lyrics for this one" }
    }
}

/// The mod's audio visualizer: a row of bars driven by the live bass /
/// mid / treble levels, glowing in the accent colour. Shown only while
/// the setting is on and a track is playing.
private struct VisualizerView: View {
    let color: Color
    @ObservedObject private var visualizer = AudioVisualizer.shared

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<28, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(color.opacity(0.55))
                        .frame(width: max(2, (geo.size.width - 27 * 3) / 28),
                               height: barHeight(i, maxHeight: geo.size.height * 0.5))
                        .shadow(color: color.opacity(0.35), radius: 6, x: 0, y: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 8)
            .opacity(0.9)
        }
    }

    private func barHeight(_ i: Int, maxHeight: CGFloat) -> CGFloat {
        // Each bar follows one band (bass / mid / treble in turn) with
        // a fixed per-bar weight, so the row reads as a spectrum.
        let band = visualizer.bands[i % 3]
        let weight = Float(0.45 + 0.55 * abs(sin(Double(i) * 1.7)))
        let h = CGFloat(max(0.06, band * weight + visualizer.level * 0.12)) * maxHeight
        return max(4, h)
    }
}

/// Full-screen artwork: the cover edge to edge on black. Tap anywhere
/// or the X to close. This is what tapping the cover in Now Playing
/// opens; the lyrics button in the bottom row still toggles lyrics.

/// Applies the mini-player -> full-player artwork morph when a namespace
/// was given; a no-op for the pushed-page player, which has no mini
/// player to morph from.
private extension View {
    @ViewBuilder
    func playerArtMorph(namespace: Namespace.ID?) -> some View {
        if let namespace {
            self.matchedGeometryEffect(id: "playerArt", in: namespace)
        } else {
            self
        }
    }
}
