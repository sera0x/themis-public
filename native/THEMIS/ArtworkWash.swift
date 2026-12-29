import SwiftUI
import UIKit
import CoreImage

extension UIImage {
    /// The dominant colour of a cover, used as the soft wash behind the now
    /// playing screen and playlist headers. Downsampled first: averaging a
    /// 1200 px cover is wasted work for one colour.
    var averageColor: Color? {
        guard let input = CIImage(image: self) else { return nil }
        let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: input,
            kCIInputExtentKey: CIVector(cgRect: input.extent),
        ])
        guard let output = filter?.outputImage else { return nil }
        var bitmap = [UInt8](repeating: 0, count: 4)
        let context = CIContext(options: [.workingColorSpace: NSNull()])
        context.render(output,
                       toBitmap: &bitmap,
                       rowBytes: 4,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8,
                       colorSpace: CGColorSpaceCreateDeviceRGB())
        let r = Double(bitmap[0]) / 255
        let g = Double(bitmap[1]) / 255
        let b = Double(bitmap[2]) / 255
        // Lift very dark covers so the wash reads as colour, not as mud.
        let lift = max(0.34, max(r, max(g, b)))
        let scale = lift > 0 ? min(1.6, 0.52 / max(0.001, (r + g + b) / 3)) : 1
        return Color(red: min(1, r * scale), green: min(1, g * scale), blue: min(1, b * scale))
    }

    /// Bundle 185: a DEEP version of the cover colour for solid
    /// surfaces that carry white text (miniplayer, Made-for-you
    /// feature card). Unlike averageColor (lifted for a wash),
    /// this caps the brightest channel at 0.36 so white 13.5pt+
    /// text stays readable on any cover, and floors it at 0.16
    /// so a near-black cover still tints instead of vanishing
    /// into the #121212 page. Hue is the cover's own; nothing
    /// is invented.
    var deepTintColor: Color? {
        guard let input = CIImage(image: self) else { return nil }
        let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: input,
            kCIInputExtentKey: CIVector(cgRect: input.extent),
        ])
        guard let output = filter?.outputImage else { return nil }
        var bitmap = [UInt8](repeating: 0, count: 4)
        let context = CIContext(options: [.workingColorSpace: NSNull()])
        context.render(output,
                       toBitmap: &bitmap,
                       rowBytes: 4,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8,
                       colorSpace: CGColorSpaceCreateDeviceRGB())
        var r = Double(bitmap[0]) / 255
        var g = Double(bitmap[1]) / 255
        var b = Double(bitmap[2]) / 255
        let peak = max(r, max(g, b))
        guard peak > 0.01 else { return nil }
        let target = min(0.36, max(0.16, peak))
        let scale = target / peak
        r *= scale; g *= scale; b *= scale
        return Color(red: r, green: g, blue: b)
    }
}

/// Vertical wash of cover colour into the black ground. It is the only place
/// the app takes colour from content instead of the single white accent, and it
/// stays under 30% so text contrast never depends on the artwork.
struct ArtworkWash: View {
    let color: Color?

    var body: some View {
        LinearGradient(
            colors: [
                (color ?? Theme.surface).opacity(0.42),
                (color ?? Theme.surface).opacity(0.16),
                // (1.17do) Restored 1.17dh: opaque at the bottom. The
                // dj 0.55 stop existed to let the blurred cover show
                // through where the transport dock sat -- both the
                // blurred backdrop and the dock are gone now, so the
                // wash fades into the background as it did before.
                Theme.bg,
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.45), value: color)
    }
}

/// Big square cover used by playlist headers and the now playing screen.
struct HeroArtwork: View {
    let url: URL?
    /// Tried when `url` fails (the track's CDN frame / raw
    /// thumbnails): the now-playing square had NO fallback, so a
    /// dead /artwork left it blank -- or, before the reset below,
    /// showing the previous song's cover.
    var fallbacks: [URL?] = []
    /// Shown while loading / when every candidate fails: a letter,
    /// never a blank grey square (IGWAGBD, 2026-12-21).
    var placeholderInitial: String? = nil
    var size: CGFloat
    /// Bundle203 fluid art: height may differ from width
    /// (fullscreen player crop). Nil = square, as before.
    var height: CGFloat? = nil
    @Binding var color: Color?

    /// Bundle 185 instant art: synchronous cache hit (row 240
    /// included via fallbacks) -- never letter placeholder
    /// when the row cover was already on screen.
    private var displayImage: UIImage? {
        if let loaded { return loaded }
        for candidate in [url] + fallbacks {
            if let hit = ImageStore.shared.cachedImage(for: candidate) { return hit }
        }
        return nil
    }

    var body: some View {
        ZStack {
            Theme.surfaceHi
            if displayImage == nil, let placeholderInitial,
               let letter = placeholderInitial.trimmingCharacters(in: .whitespaces).first {
                Text(String(letter).uppercased())
                    .font(.system(size: size * 0.28, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.35))
            }
            if let image = displayImage {
                // Day 1: fill the square (center-crop), the way Apple
                // Music and Spotify do. scaledToFit letterboxed wide
                // YouTube thumbnails with dark bands top and bottom
                // ("Art still like this"); barTrimmed already removed
                // the baked-in bars, so the fill crop only trims the
                // thumbnail's side edges.
                // Explicit square frame + clipped: crop-fill the
                // square, never letterbox with grey/black bars.
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: size, height: height ?? size)
                    .clipped()
            }
        }
        .frame(width: size, height: height ?? size)
        .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius, style: .continuous))
        .shadow(color: .black.opacity(0.5), radius: 24, y: 14)
        .task(id: ([url] + fallbacks).map { $0?.absoluteString ?? "" }.joined(separator: "|")) {
            // Clear first: a track change must never keep the
            // previous cover (or its wash colour) on screen while
            // the new art loads, or after it fails. The sync
            // cache seed in displayImage still shows instantly.
            loaded = nil
            color = displayImage?.averageColor
            // Bundle206 progressive hi-res upgrade: the old
            // firstImage race returned the FIRST cached
            // candidate -- almost always the 240px row cover --
            // and ended the task, so the 768 hero never loaded
            // and 240px was stretched ~3x over the 366pt square.
            // Now the primary (768) is always fetched to
            // completion and swaps in when it lands; a fallback
            // only fills the square until then, never final.
            if let url, let hit = ImageStore.shared.cachedImage(for: url) {
                loaded = hit
                color = hit.averageColor
                return
            }
            await withTaskGroup(of: (Bool, UIImage?).self) { group in
                group.addTask {
                    (true, await ImageStore.shared.image(for: url))
                }
                if !fallbacks.isEmpty {
                    group.addTask {
                        (false, await ImageStore.shared
                            .firstImage(candidates: fallbacks))
                    }
                }
                for await (isHiRes, image) in group {
                    if Task.isCancelled {
                        group.cancelAll()
                        break
                    }
                    guard let image else { continue }
                    if isHiRes {
                        loaded = image
                        color = image.averageColor
                        group.cancelAll()
                        break
                    }
                    if loaded == nil {
                        loaded = image
                        color = image.averageColor
                    }
                }
            }
        }
    }

    @State private var loaded: UIImage?
}
