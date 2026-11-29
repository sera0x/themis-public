import SwiftUI
import UIKit
import CoreImage

/// Share / export, the web's share sheet in the app: the ··· menu's
/// "Share artwork" draws the same 1080x1080 branded card the web makes
/// (blurred art behind, art in a rounded box, title, artist, THEMIS) and
/// "Share lyrics" shares the plain lyrics text. Both go through the
/// system share sheet, so the user can save or send them anywhere.
@MainActor
final class ShareCenter: ObservableObject {
    static let shared = ShareCenter()
    @Published var items: [Any]?
    @Published var busy = false
    @Published var notice: String?

    private init() {}

    func shareArtwork(track: Track) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            guard let url = track.artURL(size: 768),
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let art = UIImage(data: data) else {
                notice = "Could not load the artwork."
                return
            }
            guard let card = Self.makeArtCard(track: track, art: art) else {
                notice = "Could not make the artwork card."
                return
            }
            items = [card]
        }
    }

    func shareLyrics(track: Track) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            guard let videoId = track.videoId else { notice = "No lyrics for this one."; return }
            do {
                let payload = try await API.shared.lyrics(
                    videoId: videoId, title: track.title, artist: track.artist,
                    durationMs: track.durationMs ?? 0)
                let text = (payload.plain ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard payload.available, !text.isEmpty else {
                    notice = "No lyrics for this one."
                    return
                }
                let header = "\(track.title)\n\(track.artist)\n\n"
                items = [header + text]
            } catch {
                notice = "Could not load the lyrics."
            }
        }
    }

    /// The web's makeArtCard, drawn with Core Graphics: 1080 square, dark,
    /// blurred art behind, art in a 640 rounded box, title + artist bottom
    /// left, THEMIS bottom right.
    nonisolated static func makeArtCard(track: Track, art: UIImage) -> UIImage? {
        let S: CGFloat = 1080
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: S, height: S))
        return renderer.image { ctx in
            let cg = ctx.cgContext
            // Background.
            cg.setFillColor(UIColor(red: 0x08/255, green: 0x07/255, blue: 0x06/255, alpha: 1).cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: S, height: S))
            // Blurred art behind.
            if let blurred = art.blurred(radius: 70) {
                cg.saveGState()
                cg.setAlpha(0.5)
                blurred.draw(in: CGRect(x: -80, y: -80, width: S + 160, height: S + 160))
                cg.restoreGState()
            }
            // Dark scrim, darker toward the bottom.
            let scrim = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [
                    UIColor(white: 0.023, alpha: 0.45).cgColor,
                    UIColor(white: 0.023, alpha: 0.70).cgColor,
                    UIColor(white: 0.023, alpha: 0.96).cgColor,
                ] as CFArray,
                locations: [0, 0.62, 1])
            if let scrim {
                cg.drawLinearGradient(scrim, start: CGPoint(x: 0, y: 0),
                                      end: CGPoint(x: 0, y: S), options: [])
            }
            // Artwork box.
            let box: CGFloat = 640
            let bx = (S - box) / 2, by: CGFloat = 132
            let boxRect = CGRect(x: bx, y: by, width: box, height: box)
            let clip = UIBezierPath(roundedRect: boxRect, cornerRadius: 26)
            cg.saveGState()
            clip.addClip()
            art.draw(in: boxRect)
            cg.restoreGState()
            cg.setStrokeColor(UIColor(white: 1, alpha: 0.10).cgColor)
            cg.setLineWidth(2)
            clip.stroke()
            // Title + artist.
            let title = track.title.isEmpty ? "Untitled" : track.title
            let titleFont = UIFont.systemFont(ofSize: 46, weight: .semibold)
            let artistFont = UIFont.systemFont(ofSize: 31, weight: .regular)
            let para = NSMutableParagraphStyle()
            para.lineBreakMode = .byTruncatingTail
            var display = title
            while display.count > 8,
                  (display as NSString).size(withAttributes: [.font: titleFont]).width > S - 184 {
                display = String(display.dropLast(2))
            }
            if display != title { display = display.trimmingCharacters(in: .whitespaces) + "…" }
            (display as NSString).draw(at: CGPoint(x: 92, y: 872 - 46),
                withAttributes: [.font: titleFont, .foregroundColor: UIColor(white: 1, alpha: 0.96)])
            let artist = track.artist.isEmpty ? "Unknown artist" : track.artist
            (artist as NSString).draw(at: CGPoint(x: 92, y: 924 - 31),
                withAttributes: [.font: artistFont, .foregroundColor: UIColor(white: 1, alpha: 0.56)])
            // THEMIS wordmark, bottom right.
            let mark = "THEMIS"
            let markFont = UIFont.monospacedSystemFont(ofSize: 17, weight: .medium)
            let markSize = (mark as NSString).size(withAttributes: [.font: markFont])
            (mark as NSString).draw(at: CGPoint(x: S - 92 - markSize.width, y: 922 - 17),
                withAttributes: [.font: markFont, .foregroundColor: UIColor(white: 1, alpha: 0.85)])
        }
    }
}

private extension UIImage {
    func blurred(radius: CGFloat) -> UIImage? {
        guard let ci = CIImage(image: self),
              let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(ci, forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let out = filter.outputImage else { return nil }
        let context = CIContext(options: nil)
        guard let cg = context.createCGImage(out, from: ci.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// The system share sheet, presented from SwiftUI.
struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
