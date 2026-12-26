import SwiftUI

/// The web player never shows a spinner in a list: it draws the shape of the
/// content and sweeps a highlight across it. That is what this reproduces, so
/// waiting looks like the app loading rather than a different app.
struct Shimmer: ViewModifier {
    func body(content: Content) -> some View {
        content
            .overlay {
                // TimelineView, not repeatForever: a forever animation
                // outlives removal in tab/navigation stacks and leaves
                // stray fragments floating over the next screen
                // (Excel, Inbox, build 95). Timeline stops with the view.
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let phase = CGFloat(t.truncatingRemainder(dividingBy: 1.25) / 1.25) * 1.5 - 0.4
                    GeometryReader { geo in
                        LinearGradient(
                            colors: [.clear, Color.white.opacity(0.075), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: max(120, geo.size.width * 0.55))
                        .offset(x: phase * geo.size.width * 1.9)
                    }
                }
                .allowsHitTesting(false)
                .clipped()
            }
    }
}

extension View {
    func shimmer() -> some View { modifier(Shimmer()) }
}

/// One grey placeholder shape.
struct SkeletonBlock: View {
    var width: CGFloat?
    var height: CGFloat = 12
    var radius: CGFloat = 5
    var fill: Color = Theme.surface

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(fill)
            .frame(width: width, height: height)
    }
}

/// A track row with its cover, title, artist and length still loading.
struct SkeletonTrackRow: View {
    var body: some View {
        HStack(spacing: 12) {
            SkeletonBlock(width: 48, height: 48, radius: 6, fill: Theme.surfaceHi)
            VStack(alignment: .leading, spacing: 7) {
                SkeletonBlock(width: 168, height: 12)
                SkeletonBlock(width: 104, height: 10)
            }
            Spacer(minLength: 8)
            SkeletonBlock(width: 30, height: 10)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 7)
    }
}

/// A stack of placeholder rows for a list that is still loading.
struct SkeletonTracks: View {
    var count: Int = 7

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                SkeletonTrackRow()
                    .opacity(1 - Double(i) * 0.07)
                if i < count - 1 {
                    Rectangle().fill(Theme.hairline)
                        .frame(height: 1)
                        .padding(.leading, 78)
                }
            }
        }
        .shimmer()
    }
}

/// Placeholder shelf: a header and three covers.
struct SkeletonShelf: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SkeletonBlock(width: 148, height: 16)
                .padding(.horizontal, 18)
            // Bundle 185: skeleton matches the full-row shelf
            // density so Home does not jump when shelves land.
            HStack(spacing: Theme.shelfGap) {
                ForEach(0..<3, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonBlock(width: Theme.shelfCardWidth,
                                      height: Theme.shelfCardWidth,
                                      radius: Theme.artRadius,
                                      fill: Theme.surfaceHi)
                        SkeletonBlock(width: 112, height: 11)
                        SkeletonBlock(width: 74, height: 10)
                    }
                }
            }
            .padding(.horizontal, 18)
        }
        .shimmer()
    }
}

/// Placeholder grid of playlist tiles.
struct SkeletonGrid: View {
    var count: Int = 6

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    SkeletonBlock(height: 119, radius: Theme.radius, fill: Theme.surfaceHi)
                    SkeletonBlock(width: 110, height: 11)
                    SkeletonBlock(width: 64, height: 10)
                }
            }
        }
        .padding(.horizontal, 16)
        .shimmer()
    }
}

/// The three little bars the web player animates on the row that is queued or
/// playing. Used where a spinner would look foreign: buffering a track.
struct EqBars: View {
    var color: Color = .white
    var height: CGFloat = 11
    var animated: Bool = true

    var body: some View {
        Group {
            if animated {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    bars(at: context.date.timeIntervalSinceReferenceDate)
                }
            } else {
                bars(at: 0)
            }
        }
        // Breathing room, no clip (build 158): the old exact-fit
        // 12.5 frame + .clipped() shaved the left bar's edge at
        // subpixel rounding -- Excel: "playing wave clipped left".
        .frame(width: 16, height: height)
    }

    private func bars(at t: TimeInterval) -> some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(0..<3, id: \.self) { i in
                let wave = animated
                    ? 0.55 + 0.45 * sin(t * (5.5 + Double(i) * 1.7) + Double(i) * 1.3)
                    : 0.45
                Capsule()
                    .fill(color)
                    .frame(width: 2.5, height: max(2, height * CGFloat(wave)))
            }
        }
        .frame(height: height, alignment: .bottom)
    }
}

/// Small pill that says a track is ready offline.
struct OfflineBadge: View {
    var body: some View {
        WebIcon(name: .download_outline, size: 12)
            .foregroundStyle(Theme.dim)
            .accessibilityLabel("Downloaded")
    }
}

extension View {
    /// Centre a page-level loader across the full width. Bare
    /// loaders in leading stacks hug the far-left edge and clip
    /// (Excel 2026-12-21, Recs). Inline loaders (buttons, rows,
    /// miniplayer) do NOT use this.
    func centeredLoader() -> some View {
        frame(maxWidth: .infinity, alignment: .center)
    }
}

struct WavyLoader: View {
    var color: Color = .white
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<5, id: \.self) { i in
                    let wave = 0.5 + 0.5 * sin(t * 7.0 - Double(i) * 0.9)
                    Capsule().fill(color)
                        .frame(width: 3, height: 6 + 12 * CGFloat(wave))
                }
            }
        }
        // Fixed box with breathing room (build 158, same left-clip
        // class as EqBars: exact-fit 27 + clip shaved the first
        // bar). TimelineView stops when the loader leaves screen.
        .frame(width: 31, height: 18)
    }
}
