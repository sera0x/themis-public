import SwiftUI

/// The Liquid Glass rim for THEMIS's glass surfaces: light from above,
/// a bright specular line on the top edge, and no colour anywhere.
/// Apple's material is refraction + specular highlights, not rainbows
/// -- the old rainbow AngularGradient rim and the drifting rainbow sheen
/// are gone. The glass itself is clear (glassEffect .clear); this is
/// only the white light on the edge. There is deliberately no dark inner
/// edge: on clear white glass it read as darkness/frost, and the user
/// asked for white and clear.
///
/// - Light angle: vertical, from above (Apple's Icon Composer lighting).
///   The top-edge stroke is brightest and fades toward the bottom.
/// - Specular: a bright top highlight, white only.
/// - Splay: the top highlight is a soft, wide wash across the top arc
///   (and, when `wash` is true, a faint light wash spreading down from
///   the top of the surface), not a point.
/// - Dispersion: none. White highlight only, so the glass stays
///   black-and-white like the rest of THEMIS.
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
