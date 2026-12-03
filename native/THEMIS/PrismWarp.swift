import SwiftUI
import UIKit

/// Prism Warp: the cover refracted like light through a prism.
///
/// The image is drawn three times, once per colour channel, each copy
/// offset by a few points and drifting slowly, then blended additively
/// (screen) so the channels recombine into the full cover with a
/// prismatic fringe at the edges. A slow breathing scale is the warp.
/// It is a drop-in for HeroArtwork: same init, same wash-colour output,
/// so the background wash still comes from the cover.
struct PrismWarpArtwork: View {
    let url: URL?
    var size: CGFloat
    @Binding var color: Color?

    @State private var loaded: UIImage?
    @State private var phase: Double = 0

    var body: some View {
        ZStack {
            Theme.surfaceHi
            if let image = loaded {
                ZStack {
                    channel(image, tint: .red,
                            dx: 2.5 * sin(phase), dy: 1.5 * cos(phase * 0.7))
                    channel(image, tint: .green, dx: 0, dy: 0)
                    channel(image, tint: .blue,
                            dx: -2.5 * sin(phase), dy: -1.5 * cos(phase * 0.7))
                }
                .scaleEffect(1 + 0.015 * sin(phase * 0.5))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .shadow(color: .black.opacity(0.5), radius: 24, y: 14)
        .task(id: url) {
            guard let image = await ImageStore.shared.image(for: url) else { return }
            loaded = image
            color = image.averageColor
        }
        .onAppear {
            // One slow cycle (6s) that repeats seamlessly: sin/cos are
            // periodic in 2*pi, so the jump from 2*pi back to 0 is invisible.
            withAnimation(.linear(duration: 6).repeatForever(autoreverses: false)) {
                phase = .pi * 2
            }
        }
    }

    private func channel(_ image: UIImage, tint: Color, dx: Double, dy: Double) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .colorMultiply(tint)
            .blendMode(.screen)
            .offset(x: dx, y: dy)
    }
}

/// The Prism Warp switch. On by default: the user asked for it.
enum PrismWarp {
    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: "themis.prismWarp") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "themis.prismWarp") }
    }
}
