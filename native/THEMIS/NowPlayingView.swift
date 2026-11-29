import SwiftUI

struct NowPlayingView: View {
    @State private var player = Player.shared
    @Environment(\.dismiss) private var dismiss
    @State private var wash: Color?
    @State private var scrubbing: Double?
    @State private var showQueue = false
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

                VStack(alignment: .leading, spacing: 3) {
                    Text(track?.title ?? "Nothing playing")
                        .font(.system(size: 23, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text(track?.artist ?? "")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.top, 26)

                scrubber
                    .padding(.horizontal, 30)
                    .padding(.top, 16)

                controls
                    .padding(.top, 6)

                Spacer(minLength: 0)
                if showQueue { upNext }
            }
            .padding(.bottom, 16)
        }
        .screenBackground()
        .statusBarHidden(false)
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
                Text(player.isLoading ? "LOADING" : "PLAYING")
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
                Button {
                    if let track = track { Task { await library.toggleLike(track) } }
                } label: {
                    Image(systemName: track.map { library.isLiked($0) } == true ? "heart.fill" : "heart")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Like")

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
                Text("-" + TrackRow.clock(max(0, total - value)))
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(Theme.dim)
        }
    }

    private var controls: some View {
        HStack(spacing: 34) {
            Button { player.previous() } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            // The transport is always white, never painted with the cover's
            // colour: a white control reads the same on every sleeve.
            Button { player.toggle() } label: {
                ZStack {
                    Circle().fill(Color.white).frame(width: 70, height: 70)
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 27, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .offset(x: player.isPlaying ? 0 : 2)
                }
            }
            .buttonStyle(.plain)

            Button { player.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .tint(.white)
        .padding(.top, 18)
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
