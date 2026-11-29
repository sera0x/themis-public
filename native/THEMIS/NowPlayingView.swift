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
                NowPlayingArtwork(track: track, size: 296, color: $wash)
                    .padding(.horizontal, 32)
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
                    .animation(.spring(response: 0.45, dampingFraction: 0.8), value: track?.id)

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
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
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
                        Image(systemName: track.map { library.isLiked($0) } == true ? "heart.fill" : "heart")
                            .font(.system(size: 22))
                            .foregroundStyle(track.map { library.isLiked($0) } == true ? Theme.accent : .white)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Like")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.top, 26)

                scrubber
                    .padding(.horizontal, 30)
                    .padding(.top, 16)

                controls
                    .padding(.top, 6)

                extraRow

                Spacer(minLength: 0)
                if showQueue { upNext }
            }
            .padding(.bottom, 16)
        }
        .screenBackground()
        .statusBarHidden(false)
        .sheet(isPresented: $showLyrics) {
            LyricsSheet(track: track)
                .preferredColorScheme(.dark)
        }
        .task { await library.refresh() }
    }

    private var topBar: some View {
        HStack(spacing: 0) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)

            Spacer()

            VStack(spacing: 3) {
                Text(player.isLoading ? "LOADING" : "NOW PLAYING")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.6)
                    .foregroundStyle(Theme.dim)
                if player.isLoading || player.isPlaying {
                    EqBars(color: .white, height: 9)
                        .opacity(player.isLoading ? 1 : 0.55)
                }
            }

            Spacer()

            // Same three glyphs the web player shows next to the queue: the
            // heart, the up-next list and one menu for everything else.
            HStack(spacing: 0) {
                Button { withAnimation(.easeInOut(duration: 0.2)) { showQueue.toggle() } } label: {
                    Image(systemName: showQueue ? "list.bullet.circle.fill" : "list.bullet")
                        .font(.system(size: 17))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Up next")

                Button {
                    if let track { ActionCenter.shared.present(track) }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .semibold))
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
                    Image(systemName: "shuffle")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(player.isShuffled ? Theme.accent : .white)
                    if player.isShuffled { Circle().fill(Theme.accent).frame(width: 4, height: 4).offset(y: 8) }
                }
                .frame(width: 46, height: 46)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Shuffle")
            Spacer()
            Button { player.previous() } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            Spacer()
            Button { player.toggle() } label: {
                ZStack {
                    Circle().fill(Color.white).frame(width: 74, height: 74)
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 27, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .offset(x: player.isPlaying ? 0 : 2)
                }
                .scaleEffect(player.isPlaying ? 1.0 : 0.96)
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: player.isPlaying)
            }
            .buttonStyle(.plain)
            Spacer()
            Button { player.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            Spacer()
            Button { player.toggleRepeat() } label: {
                ZStack(alignment: .bottom) {
                    Image(systemName: "repeat")
                        .font(.system(size: 22, weight: .medium))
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
            Button { showLyrics = true } label: {
                Image(systemName: "quote.bubble")
                    .font(.system(size: 19))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Lyrics")
            Spacer()
            Button {
                if let track { ActionCenter.shared.present(track) }
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 19))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Share track")
        }
        .padding(.horizontal, 32)
        .padding(.top, 10)
    }

    private var upNext: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("UP NEXT")
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.5)
                .foregroundStyle(Theme.dim)
                .padding(.horizontal, 4)
            let rest = player.queue.dropFirst(player.index + 1).prefix(4)
            if rest.isEmpty {
                Text("Nothing queued")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.dim)
            } else {
                ForEach(Array(rest)) { next in
                    Button { player.skip(to: next) } label: {
                        HStack(spacing: 10) {
                            Artwork(url: next.artURL(size: 240))
                                .frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(next.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(next.artist)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.dim)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 18)
        .transition(.opacity)
    }
}

struct LyricsSheet: View {
    let track: Track?
    @Environment(\.dismiss) private var dismiss
    @State private var text: String? = nil
    @State private var loading = true
    var body: some View {
        NavigationStack {
            ScrollView {
                if loading { ProgressView().padding(.top, 40) }
                else { Text(text ?? "No lyrics for this one").font(.system(size: 16)).foregroundStyle(Theme.text).frame(maxWidth: .infinity, alignment: .leading).padding(20) }
            }
            .screenBackground()
            .navigationTitle("Lyrics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .task { await load() }
        }
    }
    private func load() async {
        loading = true; defer { loading = false }
        guard let vid = track?.videoId else { text = "No lyrics for this one"; return }
        // Server endpoint /lyrics?video_id= — same as web. Fall back gracefully.
        if let url = URL(string: API.base.absoluteString + "/lyrics?video_id=" + vid),
           let (data, _) = try? await URLSession.shared.data(from: url),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let lines = obj["lines"] as? [[String: Any]] {
                text = lines.compactMap { $0["text"] as? String }.joined(separator: "\n")
            } else if let plain = obj["lyrics"] as? String { text = plain }
            else if let plain = obj["text"] as? String { text = plain }
        }
        if (text ?? "").isEmpty { text = "No lyrics for this one" }
    }
}
