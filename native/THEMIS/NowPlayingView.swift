import SwiftUI

struct NowPlayingView: View {
    @State private var player = Player.shared
    @Environment(\.dismiss) private var dismiss
    @State private var wash: Color?
    @State private var scrubbing: Double?
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var artFullBleed = false
    @State private var library = LibraryState.shared
    @State private var downloads = DownloadStore.shared
    @State private var actions = ActionCenter.shared
    @StateObject private var share = ShareCenter.shared

    @ObservedObject private var visualizer = AudioVisualizer.shared

    private var track: Track? { player.current }

    /// The accent: fixed peach, unless "Follow artwork colours" is on,
    /// in which case it comes from the current cover's wash colour.
    private var accent: Color {
        player.followArtworkColors ? (wash ?? Theme.accent) : Theme.accent
    }

    var body: some View {
        ZStack {
            ArtworkWash(color: wash)
            // Tapping the cover makes the art cover the whole player
            // background (full-bleed, controls on top) instead of
            // opening a separate page. Darkened so the text stays
            // readable; tap the art again to shrink it back.
            if artFullBleed, let url = track?.artURL(size: 1024) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        // Web: width/height 100% + object-fit cover. The
                        // square cover scales to cover the tall screen,
                        // cropping the excess -- never stretched. Without
                        // an explicit frame the image had no container to
                        // fill and stretched to the screen's aspect ratio.
                        image.resizable().scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                    } else {
                        Color.clear
                    }
                }
                .ignoresSafeArea()
                .transition(.opacity)
                // Gradient scrim: dark where the controls sit (top bar
                // and bottom controls), clear in the middle so the art
                // shows. A flat overlay was not enough for white icons
                // on a bright cover.
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.62), location: 0),
                        .init(color: .black.opacity(0.12), location: 0.28),
                        .init(color: .black.opacity(0.10), location: 0.62),
                        .init(color: .black.opacity(0.68), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                .ignoresSafeArea()
            }
            if player.visualizerOn, player.isPlaying {
                VisualizerView(color: accent)
                    .allowsHitTesting(false)
            }

            VStack(spacing: 0) {
                topBar
                if artFullBleed {
                    // Web fullart: meta gets margin-top auto, so the
                    // title/scrubber/controls sit at the bottom, on top
                    // of the art. The stage is the background, not a row.
                    Spacer(minLength: 0)
                } else {
                    stage
                }

                HStack(alignment: .top, spacing: 14) {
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
                                dismiss()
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
                    Button {
                        Haptics.medium()
                        if let track = track { Task { await library.toggleLike(track) } }
                    } label: {
                        WebIcon(name: track.map { library.isLiked($0) } == true ? .heart : .heart_outline, size: 26)
                            .foregroundStyle(track.map { library.isLiked($0) } == true ? accent : Color.white.opacity(0.62))
                            .frame(width: 44, height: 44)
                            .heartPop(track.map { library.isLiked($0) } == true)
                    }
                    .buttonStyle(PressScale())
                    .accessibilityLabel("Like")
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
        // Tap anywhere that is not a Button toggles the full-bleed art.
        // The toggle used to live on the stage cover, which fades out
        // in full-bleed, so there was nothing left to tap to shrink it.
        .onTapGesture { withAnimation { artFullBleed.toggle() } }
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
            Button { dismiss() } label: {
                WebIcon(name: .chevron_down, size: 22)
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .npCircle()
            }
            .buttonStyle(PlainHit())

            Spacer()

            HStack(spacing: 10) {
                Button { withAnimation(.easeInOut(duration: 0.2)) { showQueue.toggle() } } label: {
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
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
                    .animation(.spring(response: 0.45, dampingFraction: 0.8), value: track?.id)
                    .opacity(artFullBleed ? 0 : 1)
                    .gesture(
                        DragGesture(minimumDistance: 30)
                            .onEnded { g in
                                if g.translation.width < -60 { player.next() }
                                else if g.translation.width > 60 { player.previous() }
                                else if g.translation.height > 60 { dismiss() }
                            }
                    )
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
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
                        .foregroundStyle(player.isShuffled ? accent : .white)
                    if player.isShuffled { Circle().fill(accent).frame(width: 4, height: 4).offset(y: 8) }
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
                        .foregroundStyle(player.repeatMode == .off ? .white : accent)
                    if player.repeatMode == .one {
                        Text("1").font(.system(size: 7.5, weight: .bold)).foregroundStyle(accent).offset(y: 8)
                    } else if player.repeatMode == .all {
                        Circle().fill(accent).frame(width: 4, height: 4).offset(y: 8)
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
            Button { withAnimation { showLyrics.toggle() } } label: {
                WebIcon(name: .lyrics24, size: 26)
                    .foregroundStyle(showLyrics ? accent : .white)
                    .frame(width: 40, height: 40)
                    .npCircle()
            }
            .buttonStyle(PlainHit())
            .accessibilityLabel("Lyrics")
            Spacer()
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
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .npCircle()
            }
            .accessibilityLabel("Playback speed")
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
private struct QueueDropDelegate: DropDelegate {
    let target: Int
    let dragged: Binding<Int?>
    let move: (Int, Int) -> Void

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        // A fast drag can release without dropEntered firing for the
        // final row, so land the item on the target here.
        if let from = dragged.wrappedValue, from != target {
            move(from, target)
        }
        dragged.wrappedValue = nil
        return true
    }
    func dropEntered(info: DropInfo) {
        guard let from = dragged.wrappedValue, from != target else { return }
        move(from, target)
        dragged.wrappedValue = target
    }
}

struct QueuePanel: View {
    @State private var player = Player.shared
    @State private var draggedRestIndex: Int?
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
                    Button { player.skip(to: track) } label: {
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
                                .onDrag {
                                    draggedRestIndex = restIndex
                                    return NSItemProvider(object: track.id as NSString)
                                }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainHit())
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
                    // The handle above carries the drag; the row itself
                    // must stay a plain scrollable row, not a drag source.
                    .onDrop(of: [.text], delegate: QueueDropDelegate(
                        target: restIndex, dragged: $draggedRestIndex,
                        move: { from, to in
                            player.moveQueue(from: IndexSet([from + player.index + 1]),
                                             to: to + player.index + 1)
                        }))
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
                            Text(line.text)
                                .font(.system(size: active ? 19 : 16, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? Theme.text : Theme.dim)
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

    private func load() async {
        loading = true
        defer { loading = false }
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
