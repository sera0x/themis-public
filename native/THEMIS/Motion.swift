import SwiftUI
import UIKit

/// Small motions. Build 162 morph spec (themis-morph-mock/SPEC.md,
/// Apple Music pattern, THEMIS heart not star): 420ms total --
/// dip 0.82x by 90ms, morph/fill by 180ms, swell by 280ms
/// (heart ~1.5x, play button slight overshoot), spring settle
/// 1.0 by 420ms. Reduced motion: instant swap. Fast repeat taps:
/// keyframeAnimator retriggers on the latest state, cancelling
/// the in-flight morph -- taps never queue.
///   viewIn .34s opacity 0 + translateY(12px) -> rest
///   rowIn  .3s  opacity 0 + translateY(7px) -> rest, 18ms stagger

/// Bundle192 (Excel pick): one tasteful transition set --
/// sheet/player/tab, no bounce, no jank. Springs are critically
/// damped-ish (0.9+) so panels settle once instead of wobbling;
/// tab is a short ease, not a slide. Reduce Motion still wins
/// in the modifiers below; system sheets keep system motion.
enum Transitions {
    static let sheet = Animation.spring(response: 0.38, dampingFraction: 0.92)
    static let player = Animation.spring(response: 0.45, dampingFraction: 0.90)
    static let tab = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.28)
}

/// Haptics, one place: a light tap when a control is pressed, so the
/// app answers the finger even before the screen changes.
enum Haptics {
    static func light() {
        let g = UIImpactFeedbackGenerator(style: .light)
        g.prepare()
        g.impactOccurred()
    }
    static func medium() {
        let g = UIImpactFeedbackGenerator(style: .medium)
        g.prepare()
        g.impactOccurred()
    }
    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

/// Press feedback: the control shrinks while the finger is down, and gives
/// a light haptic so the tap is felt instantly.
struct PressScale: ButtonStyle {
    var scale: CGFloat = 0.86
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // The icons are thin strokes inside a 40-44pt frame. Without a
            // content shape only the stroke itself was tappable, so a press
            // that landed beside the glyph did nothing: "press several times".
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { Haptics.light() }
            }
    }
}

/// Favourite morph (build 162 spec): dip 0.82x (90ms), fill swap,
/// swell ~1.5x (280ms), settle 1.0 (420ms). Unliking dips and
/// settles without the swell. One modifier for the full player,
/// mini player and rows -- the old full-player spin+splash and
/// the row pop are gone, so the heart behaves the same everywhere.
struct HeartMorph: ViewModifier {
    var trigger: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.keyframeAnimator(initialValue: 1.0, trigger: trigger) { view, scale in
                view.scaleEffect(scale)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(0.82, duration: 0.09)
                    // Keyframes closure arg is the animated value,
                    // not the trigger; branch on the captured state.
                    CubicKeyframe(trigger ? 1.5 : 1.0, duration: 0.19)
                    CubicKeyframe(1.0, duration: 0.14)
                }
            }
        }
    }
}

/// Play/pause morph (build 162 spec): the whole button dips
/// 0.82x (90ms) while the glyph crossfades/scales through the
/// swap (180ms), overshoots slightly (280ms), settles 1.0
/// (420ms). Trigger is the playing state, so a fast second tap
/// cancels to the latest state instead of queueing.
struct PlayPauseMorph: ViewModifier {
    var playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.keyframeAnimator(initialValue: 1.0, trigger: playing) { view, scale in
                view.scaleEffect(scale)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(0.82, duration: 0.09)
                    CubicKeyframe(1.1, duration: 0.19)
                    CubicKeyframe(1.0, duration: 0.14)
                }
            }
        }
    }
}

/// A screen settles in when its tab appears: fade + 12pt rise over .34s.
struct ViewEnter<T: Equatable>: ViewModifier {
    var trigger: T
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.keyframeAnimator(initialValue: Enter(opacity: 1, offset: 0), trigger: trigger) { view, v in
                view.opacity(v.opacity).offset(y: v.offset)
            } keyframes: { _ in
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(0, duration: 0.001)
                    CubicKeyframe(1, duration: 0.28)
                }
                KeyframeTrack(\.offset) {
                    LinearKeyframe(8, duration: 0.001)
                    CubicKeyframe(0, duration: 0.28)
                }
            }
        }
    }

    struct Enter { var opacity: Double; var offset: CGFloat }
}

/// A list row settles in once when its screen opens, staggered 18ms a row
/// (capped, like a human would notice, at the first 12 rows).
struct RowIn: ViewModifier {
    var index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(reduceMotion || shown ? 1 : 0)
            .offset(y: reduceMotion || shown ? 0 : 7)
            .onAppear {
                guard !shown else { return }
                withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.3)
                    .delay(Double(min(index, 12)) * 0.018)) { shown = true }
            }
    }
}

extension View {
    func heartPop(_ liked: Bool) -> some View { modifier(HeartMorph(trigger: liked)) }
    func heartSpinSplash(_ liked: Bool) -> some View { modifier(HeartMorph(trigger: liked)) }
    func playPauseMorph(_ playing: Bool) -> some View { modifier(PlayPauseMorph(playing: playing)) }
    func viewEnter<T: Equatable>(on trigger: T) -> some View { modifier(ViewEnter(trigger: trigger)) }
    func rowIn(_ index: Int) -> some View { modifier(RowIn(index: index)) }
}


/// The web's swipe-right-to-queue (bindSwipe with `visual: true`): the row
/// follows the finger at 0.6x up to 88pt, a "+ Queue" tag shows on the left
/// edge, and releasing after 30pt of mostly-horizontal travel within 0.8s
/// adds the track. Vertical drags are left alone so lists still scroll.


/// SwiftUI's `.plain` button style only hit-tests the drawn pixels of its
/// label, so thin icon strokes and padded text were hard to hit. This is the
/// same look with the whole label frame tappable.
struct PlainHit: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle())
    }
}


extension UIImage {
    /// A centred crop to width/height = `aspect`. Apple requires an animated
    /// artwork's preview image to match the aspect ratio of its key.
    func centerCropped(toAspect aspect: CGFloat) -> UIImage {
        guard let cg = cgImage, aspect > 0 else { return self }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        var rect = CGRect(x: 0, y: 0, width: w, height: h)
        if w / h > aspect {
            let nw = h * aspect
            rect = CGRect(x: (w - nw) / 2, y: 0, width: nw, height: h)
        } else {
            let nh = w / aspect
            rect = CGRect(x: 0, y: (h - nh) / 2, width: w, height: nh)
        }
        guard let out = cg.cropping(to: rect.integral) else { return self }
        return UIImage(cgImage: out, scale: scale, orientation: imageOrientation)
    }

}
