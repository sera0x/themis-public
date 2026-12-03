import SwiftUI

/// Prism Warp for the Liquid Glass: the glass refracts light like a
/// prism. A faint spectrum rim around the glass edge (the light
/// splitting into colour) plus a slow rainbow sheen drifting across
/// the surface (the warp). It sits on top of the real glassEffect /
/// material, so the glass still refracts what's behind it. It is a
/// property of the glass, applied inside `liquidGlass`, so every glass
/// surface (mini player, tab bar, top bar) gets it when it is on.
struct PrismWarpGlass<S: Shape>: ViewModifier {
    let shape: S
    @AppStorage("themis.prismWarp") private var isOn = true
    @State private var phase: Double = 0

    func body(content: Content) -> some View {
        content
            .overlay {
                if isOn && Theme.glass {
                    shape
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(colors: [
                                    .red, .orange, .yellow, .green, .blue, .purple, .red
                                ]),
                                center: .center,
                                angle: .degrees(30 * sin(phase))
                            ),
                            lineWidth: 1
                        )
                        .opacity(0.45)
                }
            }
            .overlay {
                if isOn && Theme.glass {
                    shape
                        .fill(
                            LinearGradient(
                                gradient: Gradient(colors: [
                                    Color.red.opacity(0.09),
                                    Color.orange.opacity(0.04),
                                    Color.yellow.opacity(0.04),
                                    Color.green.opacity(0.04),
                                    Color.blue.opacity(0.09),
                                ]),
                                startPoint: UnitPoint(x: 0.5 + 0.5 * sin(phase), y: 0),
                                endPoint: UnitPoint(x: 0.5 - 0.5 * sin(phase), y: 1)
                            )
                        )
                        .opacity(0.6)
                }
            }
            .onAppear {
                // One slow cycle (8s) that repeats seamlessly: sin is
                // periodic in 2*pi, so the jump from 2*pi back to 0 is
                // invisible. The rim sways gently and the sheen drifts.
                withAnimation(.linear(duration: 8).repeatForever(autoreverses: false)) {
                    phase = .pi * 2
                }
            }
    }
}

/// The Prism Warp switch. On by default: the user asked for it.
/// Reads the same key the glass modifier observes.
enum PrismWarp {
    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: "themis.prismWarp") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "themis.prismWarp") }
    }
}
