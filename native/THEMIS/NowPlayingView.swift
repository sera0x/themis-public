import SwiftUI

struct NowPlayingView: View {
    @State private var player = Player.shared
    @Environment(\.dismiss) private var dismiss
    @State private var wash: Color?
    @State private var scrubbing: Double?
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var library = LibraryState.shared
    @State private var downloads = DownloadStore.shared

    private var track: Track? { player.current }

    var body: some View {
        ZStack {
            ArtworkWash(color: wash)

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)

                // The moving cover sits on the still, with a one-tap badge to
                // turn it off; the still is now a full 1280 px render.
                if showLyrics {
                    // Web keeps lyrics inside the player sheet (np-lyrics),
                    // not in a separate popup: the cover swaps for the words.
                    LyricsPanel(track: track)
                        .frame(height: 312)
                        .padding(.horizontal, 32)
                        .transition(.opacity)
                } else {
                    NowPlayingArtwork(track: track, size: 312, color: $wash)
                        .padding(.horizontal, 32)
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: track?.id)
                        .gesture(
                            DragGesture(minimumDistance: 30)
                                .onEnded { g in
                                    if g.translation.width < -60 { player.next() }
                                    else if g.translation.width > 60 { player.previous() }
                                    else if g.translation.height > 60 { dismiss() }
                                }
                        )
                }

                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track?.title ?? "Nothing playing")
                            .font(.system(size: 23, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Button {
                            if let name = track?.artist, !name.isEmpty { ActionCenter.shared.openArtist(name) }
                        } label: {
                            HStack(spacing: 4) {
                                Text(track?.artist ?? "")
                                    .font(.system(size: 16))
                                    .foregroundStyle(Theme.dim)
                                    .lineLimit(1)
                                WebIcon(name: .chevron_forward, size: 11)
                                    .foregroundStyle(Theme.dim)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(track?.artist.isEmpty ?? true)
                    }
                    Spacer(minLength: 0)
                    Button {
                        if let track = track { Task { await library.toggleLike(track) } }
                    } label: {
                        WebIcon(name: track.map { library.isLiked($0) } == true ? .heart : .heart_outline, size: 24)
                            .foregroundStyle(track.map { library.isLiked($0) } == true ? Theme.accent : .white)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Like")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.top, 16)

                scrubber
                    .padding(.horizontal, 30)
                    .padding(.top, 14)

                controls
                    .padding(.top, 6)

                extraRow

                Spacer(minLength: 0)
            }
            .padding(.bottom, 16)
        }
        .screenBackground()
        .statusBarHidden(false)
        .overlay(alignment: .bottom) {
            if showQueue {
                QueuePanel(onClose: { withAnimation { showQueue = false } })
            }
        }
        .onAppear {
            if player.presentLyrics { showLyrics = true; player.presentLyrics = false }
            if player.presentQueue { showQueue = true; player.presentQueue = false }
        }
        .task { await library.refresh() }
    }

    private var topBar: some View {
        HStack(spacing: 0) {
            Button { dismiss() } label: {
                WebIcon(name: .chevron_down, size: 18)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)

            Spacer()

            // Web's top is just the label: no EQ bars under it.
            Text(player.isLoading ? "LOADING" : "NOW PLAYING")
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.6)
                .foregroundStyle(Theme.dim)

            Spacer()

            // Same three glyphs the web player shows next to the queue: the
            // heart, the up-next list and one menu for everything else.
            HStack(spacing: 0) {
                Button { withAnimation(.easeInOut(duration: 0.2)) { showQueue.toggle() } } label: {
                    WebIcon(name: .list_outline, size: 21)
                        .foregroundStyle(showQueue ? Theme.accent : .white)
                        .frame(width: 40, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Up next")

                Button {
                    if let track { ActionCenter.shared.present(track) }
                } label: {
                    WebIcon(name: .ellipsis_horizontal, size: 21)
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More options")
            }
        }
        .padding(.horizontal, 8)
    }

    private var scrubber: some View {
        let total = max(player.duration, 1)
        let value = scrubbing ?? player.position
        return VStack(spacing: 6) {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.14)).frame(height: 4)
                    Capsule().fill(Color.white)
                        .frame(width: max(0, min(1, value / total)) * width, height: 4)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 12, height: 12)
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
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(Theme.dim)
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Button { player.toggleShuffle() } label: {
                ZStack(alignment: .bottom) {
                    WebIcon(name: .shuffle24, size: 24)
                        .foregroundStyle(player.isShuffled ? Theme.accent : .white)
                    if player.isShuffled { Circle().fill(Theme.accent).frame(width: 4, height: 4).offset(y: 8) }
                }
                .frame(width: 46, height: 46)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Shuffle")
            Spacer()
            Button { player.previous() } label: {
                WebIcon(name: .prev24, size: 26)
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            Spacer()
            Button { player.toggle() } label: {
                ZStack {
                    Circle().fill(Color.white).frame(width: 74, height: 74)
                    WebIcon(name: player.isPlaying ? .pause24 : .play24, size: 30)
                        .foregroundStyle(Color.black)
                        .offset(x: player.isPlaying ? 0 : 2)
                }
                .scaleEffect(player.isPlaying ? 1.0 : 0.96)
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: player.isPlaying)
            }
            .buttonStyle(.plain)
            Spacer()
            Button { player.next() } label: {
                WebIcon(name: .next24, size: 26)
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            Spacer()
            Button { player.toggleRepeat() } label: {
                ZStack(alignment: .bottom) {
                    WebIcon(name: .repeat24, size: 24)
                        .foregroundStyle(player.repeatMode == .off ? .white : Theme.accent)
                    if player.repeatMode == .one {
                        Text("1").font(.system(size: 7.5, weight: .bold)).foregroundStyle(Theme.accent).offset(y: 8)
                    } else if player.repeatMode == .all {
                        Circle().fill(Theme.accent).frame(width: 4, height: 4).offset(y: 8)
                    }
                }
                .frame(width: 46, height: 46)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Repeat")
        }
        .padding(.horizontal, 32)
        .tint(.white)
        .padding(.top, 10)
    }

    private var extraRow: some View {
        HStack {
            Button { withAnimation { showLyrics.toggle() } } label: {
                WebIcon(name: .lyrics24, size: 22)
                    .foregroundStyle(showLyrics ? Theme.accent : .white)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Lyrics")
            Spacer()
            Button {
                if let track { ActionCenter.shared.present(track) }
            } label: {
                WebIcon(name: .share24, size: 22)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Share track")
        }
        .padding(.horizontal, 32)
        .padding(.top, 8)
    }

    // Queue overlay, like the web's np-queue: "Up next" + count + Close,
    // the whole remaining queue, tap to play, drag to reorder (long-press
    // handle, like the web's "Press and hold to reorder"), swipe to remove.
    // (The old inline next-4 list had none of that.)
    private var upNext: some View { EmptyView() }
}

struct QueuePanel: View {
    @State private var player = Player.shared
    var onClose: () -> Void

    var body: some View {
        let rest = Array(player.queue.dropFirst(player.index + 1))
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Up next")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text("\(rest.count)")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.dim)
                Spacer()
                Button("Close") { onClose() }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.text)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            List {
                ForEach(Array(rest.enumerated()), id: \.element.id) { _, track in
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
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 20))
                }
                .onMove { source, destination in
                    player.moveQueue(from: IndexSet(source.map { $0 + player.index + 1 }),
                                     to: destination + player.index + 1)
                }
                .onDelete { offsets in
                    player.removeFromQueue(at: IndexSet(offsets.map { $0 + player.index + 1 }))
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .frame(height: 320)
            .environment(\.editMode, .constant(.active))
        }
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.glassTint)
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Theme.glassLine, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.5), radius: 24, y: -6)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .transition(.move(edge: .bottom).combined(with: .opacity))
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
        guard let vid = track?.videoId else { plain = "No lyrics for this one"; return }
        if let url = URL(string: API.base.absoluteString + "/lyrics?video_id=" + vid),
           let (data, _) = try? await URLSession.shared.data(from: url),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let raw = obj["lines"] as? [[String: Any]] {
                lines = raw.compactMap { item in
                    guard let t = item["text"] as? String, !t.isEmpty else { return nil }
                    let ms = (item["startMs"] as? Double) ?? Double(item["startMs"] as? Int ?? 0)
                    return (start: ms / 1000, text: t)
                }
            } else if let p = obj["lyrics"] as? String { plain = p }
            else if let p = obj["text"] as? String { plain = p }
        }
        if lines.isEmpty, (plain ?? "").isEmpty { plain = "No lyrics for this one" }
    }
}
