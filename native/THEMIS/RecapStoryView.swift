import SwiftUI

/// Status-style Recap slideshow: full-screen cards, progress segments,
/// auto-advance, tap left/right, hold to pause. Landing-page model
/// (Dec 11) brought into the app.
///
/// Audio (build 104): the top track previews from its best part
/// (the hook) on Player's separate preview player. The previous
/// track pauses for the slideshow and resumes where it left off
/// on close AND on advancing past the last card; the queue is
/// never replaced (this used to playSingle(), which swapped the
/// whole queue for a radio queue and kept it after close).
struct RecapStoryView: View {
    let wrapped: WrappedPayload
    let periodLabel: String
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var progress: CGFloat = 0
    @State private var paused = false
    private let cardSeconds: Double = 4

    private var cardCount: Int { 6 }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            card
                .id(index)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 28)
            VStack {
                HStack(spacing: 6) {
                    ForEach(0..<cardCount, id: \.self) { i in
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.25))
                                Capsule().fill(Color.white)
                                    .frame(width: geo.size.width * fill(i))
                            }
                        }
                        .frame(height: 3)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                Spacer()
                Text("THEMIS")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.bottom, 20)
            }
            HStack(spacing: 0) {
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { step(-1) }
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { step(1) }
            }
            .gesture(
                LongPressGesture(minimumDuration: 0.25)
                    .onChanged { _ in paused = true }
                    .onEnded { _ in paused = false }
            )
            VStack { HStack { Spacer(); Button { finish() } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.white).frame(width: 44, height: 44).background(Circle().fill(Color.white.opacity(0.15))) } }.padding(.horizontal, 16).padding(.top, 28); Spacer() }
        }
        .onAppear { if let top = wrapped.topTracks.first { Player.shared.startRecapPreview(track: top) } }
        // Any exit route (X, advance past the end, swipe/system
        // dismissal) lands here: stop the preview, resume the
        // previous track. stopRecapPreview is idempotent, so
        // finish() calling it first is safe.
        .onDisappear { Player.shared.stopRecapPreview() }
        .onChange(of: paused) { _, held in
            Player.shared.setRecapPreviewHeld(held)
        }
        .task(id: index) {
            progress = 0
            let steps = 80
            for s in 0..<steps {
                try? await Task.sleep(nanoseconds: UInt64(cardSeconds / Double(steps) * 1_000_000_000))
                if Task.isCancelled { return }
                while paused {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    if Task.isCancelled { return }
                }
                progress = CGFloat(s + 1) / CGFloat(steps)
            }
            step(1)
        }
    }

    private func fill(_ i: Int) -> CGFloat {
        if i < index { return 1 }
        if i == index { return progress }
        return 0
    }

    /// Close the slideshow: stop the preview and resume the
    /// previous track, then dismiss. Used by the X and by
    /// advancing past the last card alike.
    private func finish() {
        Player.shared.stopRecapPreview()
        dismiss()
    }

    private func step(_ d: Int) {
        let next = index + d
        if next < 0 { withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { index = 0 }; return }
        if next >= cardCount { finish(); return }
        withAnimation(.easeInOut(duration: 0.25)) { withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { index = next } }
    }

    @ViewBuilder private var card: some View {
        switch index {
        case 0:
            VStack(alignment: .leading, spacing: 12) {
                Text(periodLabel.uppercased())
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
                Text("Your\nRecap")
                    .font(.system(size: 64, weight: .heavy))
                    .foregroundStyle(.white)
                if let g = wrapped.topGenres.first {
                    Text("It sounded like \(g.label.lowercased()).")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case 1:
            VStack(alignment: .leading, spacing: 8) {
                // Count finishes at 70% of the card and holds the
                // final number: deriving it from raw progress (plus
                // the numericText transition lagging behind 80 rapid
                // updates) left it still counting after the card
                // had already advanced.
                Text("\(Int(Double(wrapped.minutes) * Double(min(progress / 0.7, 1))))")
                    .font(.system(size: 96, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                Text("minutes · \(wrapped.plays) plays")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                Text("\(wrapped.uniqueArtists) artists, \(wrapped.uniqueTracks) tracks")
                    .foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case 2:
            VStack(alignment: .leading, spacing: 16) {
                Text("TOP ARTIST")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
                if let a = wrapped.topArtists.first {
                    if let t = a.thumbnail, let url = URL(string: t) {
                        AsyncImage(url: url) { img in
                            img.resizable().scaledToFill()
                        } placeholder: { Color.white.opacity(0.1) }
                        .frame(width: 220, height: 220)
                        .clipShape(Circle())
                        .grayscale(1)
                    }
                    Text(a.name)
                        .font(.system(size: 44, weight: .heavy))
                        .foregroundStyle(.white)
                    Text("\(a.plays) plays · \(a.minutes) min")
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case 3:
            VStack(alignment: .leading, spacing: 14) {
                Text("TOP 5")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
                ForEach(Array(wrapped.topArtists.prefix(5).enumerated()), id: \.offset) { i, a in
                    HStack {
                        Text("\(i + 1)").foregroundStyle(.white.opacity(0.5))
                        Text(a.name).font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
                        Spacer()
                        Text("\(a.plays)").foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case 4:
            VStack(alignment: .leading, spacing: 14) {
                Text("ON REPEAT")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
                if let t = wrapped.topTracks.first {
                    Text(t.title)
                        .font(.system(size: 40, weight: .heavy))
                        .foregroundStyle(.white)
                    Text(t.artist)
                        .font(.system(size: 20))
                        .foregroundStyle(.white.opacity(0.7))
                }
                ForEach(Array(wrapped.topGenres.prefix(3).enumerated()), id: \.offset) { _, g in
                    HStack {
                        Text(g.label).foregroundStyle(.white)
                        Spacer()
                        Text("\(g.plays) plays").foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 12) {
                Text("That's\nyour sound.")
                    .font(.system(size: 52, weight: .heavy))
                    .foregroundStyle(.white)
                Text("Your chief music officer.")
                    .foregroundStyle(.white.opacity(0.7))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
