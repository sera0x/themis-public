import SwiftUI
import UIKit

/// The web's small motions, ported by their CSS values (app.css):
///   .np-like:active   transform: scale(.86)
///   heartPop          .34s  scale .7 -> 1.22 (55%) -> 1
///   viewIn            .34s  opacity 0 + translateY(12px) -> rest
///   rowIn             .3s   opacity 0 + translateY(7px) -> rest, 18ms stagger
/// All of them stand still when Reduce Motion is on, like the web's
/// prefers-reduced-motion rules.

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

/// The heart pops each time `trigger` flips to liked.
struct HeartPop: ViewModifier {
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
                    LinearKeyframe(0.7, duration: 0.001)
                    CubicKeyframe(1.22, duration: 0.19)
                    CubicKeyframe(1.0, duration: 0.15)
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
                    CubicKeyframe(1, duration: 0.34)
                }
                KeyframeTrack(\.offset) {
                    LinearKeyframe(12, duration: 0.001)
                    CubicKeyframe(0, duration: 0.34)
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
    func heartPop(_ liked: Bool) -> some View { modifier(HeartPop(trigger: liked)) }
    func viewEnter<T: Equatable>(on trigger: T) -> some View { modifier(ViewEnter(trigger: trigger)) }
    func rowIn(_ index: Int) -> some View { modifier(RowIn(index: index)) }
}


/// The web's swipe-right-to-queue (bindSwipe with `visual: true`): the row
/// follows the finger at 0.6x up to 88pt, a "+ Queue" tag shows on the left
/// edge, and releasing after 30pt of mostly-horizontal travel within 0.8s
/// adds the track. Vertical drags are left alone so lists still scroll.
struct SwipeToQueue: ViewModifier {
    let track: Track
    @State private var dx: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(x: dx)
            .background(alignment: .leading) {
                if dx > 4 {
                    HStack(spacing: 6) {
                        WebIcon(name: .add, size: 14)
                        Text("Queue").font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
                    .padding(.leading, 4)
                    .opacity(min(1, Double(dx / 40)))
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { v in
                        let x = v.translation.width, y = v.translation.height
                        guard x > 0, abs(x) > abs(y) * 1.2 else {
                            if dx != 0 { withAnimation(.easeOut(duration: 0.15)) { dx = 0 } }
                            return
                        }
                        dx = min(88, x * 0.6)
                        // Arm the tap suppression now, while the finger is
                        // still down: the row's Button fires on the lift,
                        // which is the same touch-up that ends this drag.
                        if x > 30, abs(x) > abs(y) * 1.25 {
                            Player.shared.suppressPlayUntil = Date().addingTimeInterval(0.6)
                        }
                    }
                    .onEnded { v in
                        let x = v.translation.width, y = v.translation.height
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { dx = 0 }
                        // Distance and direction only: a deliberate swipe
                        // counts however long it took, so slow swipes work.
                        if x > 30, abs(x) > abs(y) * 1.25 {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            Player.shared.suppressPlayUntil = Date().addingTimeInterval(0.6)
                            Player.shared.addToQueue(track)
                        }
                    }
            )
    }
}

extension View {
    func swipeToQueue(_ track: Track) -> some View { modifier(SwipeToQueue(track: track)) }
}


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
