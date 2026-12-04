import SwiftUI

/// The Liquid Glass rim for THEMIS's glass surfaces: light from above,
/// a bright specular line on the top edge, a thin dark inner edge, and
/// no colour anywhere. Apple's material is refraction + specular
/// highlights, not rainbows -- the old rainbow AngularGradient rim and
/// the drifting rainbow sheen are gone. The real refraction/blur still
/// comes from the system's glassEffect underneath; this is only the
/// light on the edge.
///
/// - Light angle: vertical, from above (Apple's Icon Composer lighting).
///   The top-edge stroke is brightest and fades toward the bottom.
/// - Specular (iOS 27): a brighter top highlight than the old faint rim.
/// - Darker edge (iOS 27): a thin dark line just inside the rim.
/// - Splay: the top highlight is a soft, wide wash across the top arc
///   (and, when `wash` is true, a faint light wash spreading down from
///   the top of the surface), not a point.
/// - Dispersion: none. White highlight + black edge only, so the glass
///   stays black-and-white like the rest of THEMIS.
///
/// It only draws in glass mode (Theme.glass); classic mode is untouched.
/// The overlays never take touches, so the rim can never cover a button
/// again. `wash` is true only where the rim sits behind the content
/// (the tab lens); on bars and pills the wash would veil the text and
/// icons, so those pass `wash: false` and get the rim alone.
struct PrismWarpGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    var wash: Bool = true

    func body(content: Content) -> some View {
        content
            // Dark inner edge: a thin dark line just inside the rim.
            .overlay {
                if Theme.glass {
                    shape
                        .inset(by: 1.5)
                        .stroke(Color.black.opacity(0.35), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            // Top light wash (splay): a soft white wash spreading from
            // the top across the surface. Only where the rim is behind
            // the content; elsewhere it would veil text and icons.
            .overlay {
                if Theme.glass, wash {
                    shape
                        .fill(
                            LinearGradient(
                                gradient: Gradient(colors: [
                                    Color.white.opacity(0.08),
                                    Color.white.opacity(0.0)
                                ]),
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                        .allowsHitTesting(false)
                }
            }
            // Top specular: bright along the top edge, fading toward the
            // bottom. The gradient runs down the shape, so the highlight
            // is wide across the top arc and gone by the lower half.
            .overlay {
                if Theme.glass {
                    shape
                        .stroke(
                            LinearGradient(
                                gradient: Gradient(stops: [
                                    .init(color: Color.white.opacity(0.9), location: 0.0),
                                    .init(color: Color.white.opacity(0.35), location: 0.35),
                                    .init(color: Color.white.opacity(0.0), location: 0.6)
                                ]),
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1.25
                        )
                        .allowsHitTesting(false)
                }
            }
    }
}
