import SwiftUI
import UIKit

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

/// Bundle201 (Excel): pull-to-refresh shows the THEMIS wavy
/// loader. The loader fades/scales in with the pull itself
/// (iOS 18 scroll geometry; deployment target is 17, so it
/// sits behind #available like Home's endless trigger) and
/// stays while the refresh runs, so it is visible on the pull
/// down and through the reload. The system refreshable action
/// still does the work.
/// Links/spinner fix 2026-12-30 (Excel: loading circle plus
/// spinner duplicate): .refreshable also showed the system
/// UIRefreshControl spinner beside the wavy loader -- two
/// indicators for one refresh. RefreshControlHider clears the
/// system spinner's tint so the wavy loader is the only one.
struct ThemisPullRefresh: ViewModifier {
    var topPadding: CGFloat = 14
    let action: () async -> Void
    @State private var pull: CGFloat = 0
    @State private var refreshing = false

    func body(content: Content) -> some View {
        content
            .refreshable {
                refreshing = true
                await action()
                refreshing = false
            }
            .overlay(alignment: .top) {
                if refreshing || pull > 10 {
                    WavyLoader()
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .barGlass(Capsule())
                        .opacity(refreshing ? 1 : min(1, pull / 55))
                        .scaleEffect(refreshing ? 1 : 0.7 + 0.3 * min(1, pull / 55))
                        .padding(.top, topPadding)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("themis-pull-loader")
                }
            }
            .modifier(PullOffsetReader(pull: $pull))
            .background(RefreshControlHider())
    }
}

/// Hides the system pull-to-refresh spinner (tint clear) on
/// every scroll view in the window: THEMIS pull-refresh is the
/// wavy loader only, never wavy + system spinner together.
private struct RefreshControlHider: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.isUserInteractionEnabled = false
        DispatchQueue.main.async { Self.hide(from: v) }
        return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async { Self.hide(from: uiView) }
    }
    private static func hide(from view: UIView) {
        guard let root = view.window else { return }
        var stack: [UIView] = [root]
        while let v = stack.popLast() {
            if let scroll = v as? UIScrollView {
                scroll.refreshControl?.tintColor = .clear
            }
            stack.append(contentsOf: v.subviews)
        }
    }
}

/// Reads how far the scroll view is pulled past its top.
/// contentOffset.y rests at -contentInsets.top; pulling down
/// drives it further negative, so pull = -(offset + inset).
private struct PullOffsetReader: ViewModifier {
    @Binding var pull: CGFloat
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self, of: { geo in
                max(0, -(geo.contentOffset.y + geo.contentInsets.top))
            }, action: { _, value in
                pull = value
            })
        } else {
            content
        }
    }
}

extension View {
    func themisPullRefresh(topPadding: CGFloat = 14,
                           action: @escaping () async -> Void) -> some View {
        modifier(ThemisPullRefresh(topPadding: topPadding, action: action))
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
