import SwiftUI

/// Opening animation A — "Draw-On waveform" (Excel: "like a wave").
///
/// The logo mark is two crossing waves, so it draws itself: five white
/// strands stroke-trim left to right over ~0.92s, then crossfade into the
/// real LaunchLogo asset so the settled mark is pixel-exact, while the
/// THEMIS letters tighten from wide tracking to their resting spacing.
/// Total on screen ~1.2s, then the overlay fades and is removed.
///
/// It is an overlay only: RootView's content and the session restore run
/// underneath from the first frame, so loading is never blocked and
/// nothing here touches playback (no autoplay). A tap skips it.
/// Reduce Motion gets the finished mark + wordmark as a static card with
/// a 200ms fade in and out, no drawing and no letter movement.
///
/// CI hooks (same pattern as -THEMIS_FORCE_ONBOARDING):
///   -THEMIS_SKIP_OPENING            other screenshot tests bypass it so
///                                   their taps land on the real screen
///   -THEMIS_OPENING_STAGE=start|mid|end
///                                   freeze the draw at that frame, held
///                                   on screen for a screenshot
///   -THEMIS_OPENING_REDUCE_MOTION   force the Reduce Motion path
struct OpeningAnimationView: View {
    /// Non-nil only for the CI stage screenshots: holds that frame.
    var frozenProgress: Double?
    var onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    @State private var appeared = false
    @State private var dismissed = false

    private var effectiveReduceMotion: Bool {
        reduceMotion
            || ProcessInfo.processInfo.arguments.contains("-THEMIS_OPENING_REDUCE_MOTION")
    }

    /// Whether RootView should skip the overlay entirely. Normal launches
    /// always show it; only the CI screenshot launches opt out.
    static var shouldSkip: Bool {
        let args = ProcessInfo.processInfo.arguments
        if args.contains(where: { $0.hasPrefix("-THEMIS_OPENING_STAGE") }) { return false }
        return args.contains("-THEMIS_SKIP_OPENING")
            || ProcessInfo.processInfo.environment["THEMIS_SEED_WIDGET"] == "1"
    }

    static var frozenStageProgress: Double? {
        for arg in ProcessInfo.processInfo.arguments
        where arg.hasPrefix("-THEMIS_OPENING_STAGE=") {
            switch String(arg.dropFirst("-THEMIS_OPENING_STAGE=".count)) {
            case "start": return 0.12
            case "mid": return 0.52
            case "end": return 1.0
            default: return nil
            }
        }
        return nil
    }

    var body: some View {
        Group {
            if let frozenProgress {
                content(progress: frozenProgress)
            } else if effectiveReduceMotion {
                content(progress: 1)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                    content(progress: Self.drawProgress(
                        elapsed: context.date.timeIntervalSince(start)))
                }
            }
        }
        .opacity(dismissed ? 0 : (effectiveReduceMotion && frozenProgress == nil && !appeared ? 0 : 1))
        .animation(.easeOut(duration: 0.2), value: appeared)
        .animation(.easeOut(duration: effectiveReduceMotion ? 0.2 : 0.18), value: dismissed)
        .contentShape(Rectangle())
        .onTapGesture { dismiss() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("THEMIS")
        .accessibilityHint("Tap to skip")
        .accessibilityIdentifier("opening-animation")
        .onAppear {
            start = Date()
            appeared = true
        }
        .task {
            // Frozen CI frames hold until tapped; live launches dismiss
            // themselves at ~1.2s (650ms static hold for Reduce Motion,
            // then its 200ms fade).
            guard frozenProgress == nil else { return }
            let hold = effectiveReduceMotion ? 650 : 1200
            try? await Task.sleep(for: .milliseconds(hold))
            if !Task.isCancelled { dismiss() }
        }
    }

    private func dismiss() {
        guard !dismissed else { return }
        dismissed = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(effectiveReduceMotion ? 210 : 190))
            onFinish()
        }
    }

    /// 0→1 over 0.92s with a smoothstep ease: the wave head leaves
    /// gently, travels, and settles into the finished mark.
    static func drawProgress(elapsed: TimeInterval) -> Double {
        let p = min(1, max(0, elapsed / 0.92))
        return p * p * (3 - 2 * p)
    }

    private func content(progress: Double) -> some View {
        // The real asset takes over for the last stretch so the mark
        // that settles is the exact logo, not the stroke approximation.
        let settle = Self.clamp((progress - 0.86) / 0.14)
        let letterP = Self.clamp((progress - 0.10) / 0.72)

        return ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 10) {
                ZStack {
                    ForEach(Array(Self.strands.enumerated()), id: \.offset) { _, strand in
                        WaveStrand(strand: strand)
                            .trim(from: 0, to: strand.trim(at: progress))
                            .stroke(Color.white,
                                    style: StrokeStyle(lineWidth: 176 * 34 / 480,
                                                       lineCap: .round, lineJoin: .round))
                    }
                    .opacity(1 - settle)
                    .shadow(color: .white.opacity(0.35 * (1 - settle)), radius: 7)
                    Image("LaunchLogo")
                        .resizable()
                        .scaledToFit()
                        .opacity(settle)
                }
                .frame(width: 176, height: 176)

                HStack(spacing: 16 - 10.5 * letterP) {
                    ForEach(Array("THEMIS".enumerated()), id: \.offset) { index, letter in
                        Text(String(letter))
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Theme.text.opacity(0.92))
                            .opacity(Self.clamp(letterP * 1.5 - Double(index) * 0.07))
                    }
                }
                .offset(y: 6 * (1 - letterP))
                // Optical centre: the mark's ink sits high in its square
                // frame, so nudge the whole lockup up a touch.
                .padding(.bottom, 26)
            }
        }
    }

    static func clamp(_ value: Double) -> Double {
        min(1, max(0, value))
    }

    /// The five strands of the mark, traced from LaunchLogo's centre
    /// lines in its 480×480 space. Each has the window of the overall
    /// draw during which it trims in, so the head travels left→right:
    /// the left branches first, the diagonal between the two lenses in
    /// the middle, the right branch last.
    struct Strand {
        var start: (Double, Double)
        /// Cubic segments as (c1x, c1y, c2x, c2y, x, y).
        var curves: [(Double, Double, Double, Double, Double, Double)]
        var window: ClosedRange<Double>

        func trim(at progress: Double) -> Double {
            OpeningAnimationView.clamp(
                (progress - window.lowerBound) / (window.upperBound - window.lowerBound))
        }
    }

    static let strands: [Strand] = [
        // Top wave: left tip, over the peak, down into the right lens,
        // out to the upper-right tip.
        Strand(start: (10, 156), curves: [
            (32, 102, 72, 66, 122, 65),
            (172, 64, 216, 104, 252, 138),
            (288, 172, 326, 188, 366, 187),
            (406, 186, 442, 168, 464, 140),
        ], window: 0.0...0.98),
        // Bottom wave: lower-left tip, through the left lens, under the
        // trough, out to the lower-right tip.
        Strand(start: (12, 366), curves: [
            (44, 332, 78, 306, 114, 292),
            (162, 294, 206, 318, 242, 344),
            (286, 378, 322, 410, 362, 412),
            (404, 414, 442, 392, 464, 354),
        ], window: 0.0...0.98),
        // Left branch: middle-left tip into the left lens.
        Strand(start: (12, 260), curves: [
            (48, 276, 82, 288, 114, 292),
        ], window: 0.0...0.24),
        // Diagonal: left lens up through the centre to the right lens.
        Strand(start: (114, 292), curves: [
            (168, 276, 210, 256, 240, 240),
            (276, 221, 322, 199, 366, 187),
        ], window: 0.18...0.82),
        // Right branch: right lens out to the middle-right tip.
        Strand(start: (366, 187), curves: [
            (408, 194, 444, 218, 464, 250),
        ], window: 0.76...1.0),
    ]
}

/// One strand of the mark as a strokable, trimmable shape.
private struct WaveStrand: Shape {
    var strand: OpeningAnimationView.Strand

    func path(in rect: CGRect) -> Path {
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + x / 480 * rect.width,
                    y: rect.minY + y / 480 * rect.height)
        }
        var path = Path()
        path.move(to: point(strand.start.0, strand.start.1))
        for curve in strand.curves {
            path.addCurve(to: point(curve.4, curve.5),
                          control1: point(curve.0, curve.1),
                          control2: point(curve.2, curve.3))
        }
        return path
    }
}
