import SwiftUI
import UIKit
import CoreImage
import Photos
import MessageUI

/// Share / export, redesigned: the ··· menu's "Share artwork" draws a
/// vinyl-style 1080x1080 card (art as a record, big title, accent
/// equaliser bars, THEMIS) and "Share lyrics" draws a 1080x1350 lyrics
/// sheet (small round art, title, accent rule, the lyrics, THEMIS) plus
/// the plain lyrics text so it stays copyable. Both go through the system
/// share sheet, so the user can save or send them anywhere.
@MainActor
final class ShareCenter: ObservableObject {
    static let shared = ShareCenter()
    @Published var items: [Any]?
    @Published var preview: SharePreview?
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
            // The in-app preview page, like Spotify: the card first, then
            // Save or Share from there. The action sheet closes so the
            // preview is the thing on top.
            preview = SharePreview(image: card, text: nil, track: track, kind: .artwork)
            ActionCenter.shared.track = nil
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
                // The designed lyrics image on the preview page, the plain
                // text alongside it so the lyrics stay copyable.
                let header = "\(track.title)\n\(track.artist)\n\n"
                if let url = track.artURL(size: 768),
                   let (data, _) = try? await URLSession.shared.data(from: url),
                   let art = UIImage(data: data),
                   let card = Self.makeLyricsCard(track: track, art: art, lyrics: text) {
                    preview = SharePreview(image: card, text: header + text,
                                           track: track, kind: .lyrics)
                    ActionCenter.shared.track = nil
                } else {
                    // No art to draw the card with: share the text directly.
                    items = [header + text]
                    ActionCenter.shared.track = nil
                }
            } catch {
                notice = "Could not load the lyrics."
            }
        }
    }

    /// The top view controller, for presenting a UIKit share controller.
    private func topViewController() -> UIViewController? {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let window = scene.windows.first(where: { $0.isKeyWindow }) else { return nil }
        var vc = window.rootViewController
        while let presented = vc?.presentedViewController { vc = presented }
        return vc
    }
    /// Held so the document interaction controller is not deallocated
    /// while WhatsApp is opening.
    private var whatsAppDoc: UIDocumentInteractionController?

    /// Copy a link to the song (its YouTube page) to the clipboard.
    func copyLink() {
        guard let videoId = preview?.track.videoId else { return }
        UIPasteboard.general.string = "https://www.youtube.com/watch?v=\(videoId)"
        notice = "Link copied."
    }

    /// Hand the card image to WhatsApp directly (no system share menu).
    func shareToWhatsApp() {
        guard let image = preview?.image,
              let data = image.jpegData(compressionQuality: 0.92) else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("themis-card.jpg")
        do { try data.write(to: url) } catch { notice = "Could not prepare the image."; return }
        guard let vc = topViewController() else { return }
        let doc = UIDocumentInteractionController(url: url)
        doc.uti = "net.whatsapp.image"
        whatsAppDoc = doc
        if doc.presentOpenInMenu(from: .zero, in: vc.view, animated: true) {
            notice = nil
        } else {
            notice = "WhatsApp is not installed."
        }
    }

    /// Hand the card to Instagram Stories directly (no system share menu).
    func shareToInstagramStories() {
        guard let image = preview?.image,
              let data = image.jpegData(compressionQuality: 0.92) else { return }
        var item: [String: Any] = ["com.instagram.sharedSticker.backgroundImage": data]
        if let videoId = preview?.track.videoId {
            item["com.instagram.sharedSticker.contentURL"] =
                "https://www.youtube.com/watch?v=\(videoId)"
        }
        UIPasteboard.general.items = [item]
        if let url = URL(string: "instagram-stories://share"),
           UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        } else {
            notice = "Instagram is not installed."
        }
    }

    /// From the preview page: hand the card (and the lyrics text) to the
    /// system share sheet.
    func shareFromPreview() {
        guard let preview else { return }
        var shareItems: [Any] = [preview.image]
        if let text = preview.text { shareItems.append(text) }
        items = shareItems
    }

    /// From the preview page: write the card to Photos.
    func savePreviewImage() {
        guard let image = preview?.image else { return }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor in
                    self.notice = "Allow photo access in Settings to save."
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }) { success, _ in
                Task { @MainActor in
                    self.notice = success ? "Saved to Photos." : "Could not save."
                }
            }
        }
    }

    /// THEMIS peach, the card accent (equaliser bars, vinyl dot, rule).
    nonisolated static let peach = UIColor(red: 1.0, green: 0.54, blue: 0.36, alpha: 1)
    nonisolated static let ink = UIColor(red: 0x0B / 255, green: 0x0A / 255, blue: 0x09 / 255, alpha: 1)

    /// The artwork card, vinyl style: 1080 square, deep black, blurred art
    /// behind, the art as a record with a spindle dot, big centred title,
    /// artist, peach equaliser bars, THEMIS.
    nonisolated static func makeArtCard(track: Track, art: UIImage) -> UIImage? {
        let S: CGFloat = 1080
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: S, height: S))
        return renderer.image { ctx in
            let cg = ctx.cgContext
            // Background.
            cg.setFillColor(ink.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: S, height: S))
            // Blurred art behind, for atmosphere.
            if let blurred = art.blurred(radius: 70) {
                cg.saveGState()
                cg.setAlpha(0.32)
                blurred.draw(in: CGRect(x: -80, y: -80, width: S + 160, height: S + 160))
                cg.restoreGState()
            }
            // Scrim, darker toward the bottom so the type reads.
            let scrim = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [
                    UIColor(white: 0.02, alpha: 0.30).cgColor,
                    UIColor(white: 0.02, alpha: 0.55).cgColor,
                    UIColor(white: 0.02, alpha: 0.85).cgColor,
                ] as CFArray,
                locations: [0, 0.55, 1])
            if let scrim {
                cg.drawLinearGradient(scrim, start: CGPoint(x: 0, y: 0),
                                      end: CGPoint(x: 0, y: S), options: [])
            }
            // Vinyl disc: the art as a record, ring, spindle hole + peach dot.
            let discR: CGFloat = 300
            let discC = CGPoint(x: S / 2, y: 420)
            let discRect = CGRect(x: discC.x - discR, y: discC.y - discR,
                                  width: discR * 2, height: discR * 2)
            let discClip = UIBezierPath(ovalIn: discRect)
            cg.saveGState()
            discClip.addClip()
            art.draw(in: discRect)
            cg.restoreGState()
            cg.setStrokeColor(UIColor(white: 1, alpha: 0.20).cgColor)
            cg.setLineWidth(2)
            discClip.stroke()
            // Spindle hole.
            cg.setFillColor(ink.cgColor)
            cg.fillEllipse(in: CGRect(x: discC.x - 30, y: discC.y - 30, width: 60, height: 60))
            cg.setFillColor(peach.cgColor)
            cg.fillEllipse(in: CGRect(x: discC.x - 7, y: discC.y - 7, width: 14, height: 14))
            // Title, centred, shrinks to fit (two lines at most).
            let title = track.title.isEmpty ? "Untitled" : track.title
            var titleSize: CGFloat = 54
            var titleFont = UIFont.systemFont(ofSize: titleSize, weight: .bold)
            while titleSize > 32 {
                let w = (title as NSString).size(withAttributes: [.font: titleFont]).width
                if w <= 920 { break }
                let longest = title.split(separator: " ")
                    .map { (String($0) as NSString).size(withAttributes: [.font: titleFont]).width }
                    .max() ?? 0
                if longest <= 920 { break }
                titleSize -= 2
                titleFont = UIFont.systemFont(ofSize: titleSize, weight: .bold)
            }
            let centerPara = NSMutableParagraphStyle()
            centerPara.alignment = .center
            centerPara.lineBreakMode = .byTruncatingTail
            (title as NSString).draw(
                in: CGRect(x: 80, y: 750, width: 920, height: 120),
                withAttributes: [.font: titleFont,
                                 .foregroundColor: UIColor(white: 1, alpha: 0.97),
                                 .paragraphStyle: centerPara])
            // Artist, centred.
            let artist = track.artist.isEmpty ? "Unknown artist" : track.artist
            (artist as NSString).draw(
                in: CGRect(x: 80, y: 880, width: 920, height: 38),
                withAttributes: [.font: UIFont.systemFont(ofSize: 30, weight: .regular),
                                 .foregroundColor: UIColor(white: 1, alpha: 0.62),
                                 .paragraphStyle: centerPara])
            // Peach equaliser bars.
            let heights: [CGFloat] = [18, 34, 52, 38, 56, 30, 44]
            let barW: CGFloat = 10, gap: CGFloat = 14
            let totalW = CGFloat(heights.count) * barW + CGFloat(heights.count - 1) * gap
            var bx = S / 2 - totalW / 2
            let baseline: CGFloat = 978
            cg.setFillColor(peach.cgColor)
            for h in heights {
                let r = CGRect(x: bx, y: baseline - h, width: barW, height: h)
                UIBezierPath(roundedRect: r, cornerRadius: 5).fill()
                bx += barW + gap
            }
            // THEMIS wordmark, centred at the bottom.
            let mark = "THEMIS"
            (mark as NSString).draw(
                in: CGRect(x: 80, y: 1024, width: 920, height: 24),
                withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 17, weight: .medium),
                                 .foregroundColor: UIColor(white: 1, alpha: 0.55),
                                 .paragraphStyle: centerPara])
        }
    }

    /// The lyrics sheet: 1080x1350 portrait, small round art, title,
    /// artist, peach rule, the lyrics centred, THEMIS at the bottom.
    nonisolated static func makeLyricsCard(track: Track, art: UIImage, lyrics: String) -> UIImage? {
        let W: CGFloat = 1080, H: CGFloat = 1350
        // First 14 non-empty lines; a long line is cut so it cannot wrap
        // past the sheet.
        var lines = lyrics.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let more = lines.count > 14
        lines = Array(lines.prefix(14)).map { line in
            line.count > 46 ? String(line.prefix(44)).trimmingCharacters(in: .whitespaces) + "…" : line
        }
        if more { lines.append("…") }
        guard !lines.isEmpty else { return nil }
        let body = lines.joined(separator: "\n")
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: W, height: H))
        return renderer.image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(ink.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: W, height: H))
            if let blurred = art.blurred(radius: 70) {
                cg.saveGState()
                cg.setAlpha(0.28)
                blurred.draw(in: CGRect(x: -80, y: -80, width: W + 160, height: H + 160))
                cg.restoreGState()
            }
            let scrim = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [
                    UIColor(white: 0.02, alpha: 0.35).cgColor,
                    UIColor(white: 0.02, alpha: 0.60).cgColor,
                    UIColor(white: 0.02, alpha: 0.82).cgColor,
                ] as CFArray,
                locations: [0, 0.5, 1])
            if let scrim {
                cg.drawLinearGradient(scrim, start: CGPoint(x: 0, y: 0),
                                      end: CGPoint(x: 0, y: H), options: [])
            }
            // Small round art.
            let artR: CGFloat = 85
            let artC = CGPoint(x: W / 2, y: 205)
            let artRect = CGRect(x: artC.x - artR, y: artC.y - artR,
                                 width: artR * 2, height: artR * 2)
            let artClip = UIBezierPath(ovalIn: artRect)
            cg.saveGState()
            artClip.addClip()
            art.draw(in: artRect)
            cg.restoreGState()
            cg.setStrokeColor(UIColor(white: 1, alpha: 0.20).cgColor)
            cg.setLineWidth(2)
            artClip.stroke()
            let centerPara = NSMutableParagraphStyle()
            centerPara.alignment = .center
            centerPara.lineBreakMode = .byTruncatingTail
            // Title.
            let title = track.title.isEmpty ? "Untitled" : track.title
            var titleSize: CGFloat = 44
            var titleFont = UIFont.systemFont(ofSize: titleSize, weight: .bold)
            while titleSize > 30,
                  (title as NSString).size(withAttributes: [.font: titleFont]).width > 920 {
                titleSize -= 2
                titleFont = UIFont.systemFont(ofSize: titleSize, weight: .bold)
            }
            (title as NSString).draw(
                in: CGRect(x: 80, y: 315, width: 920, height: 56),
                withAttributes: [.font: titleFont,
                                 .foregroundColor: UIColor(white: 1, alpha: 0.97),
                                 .paragraphStyle: centerPara])
            // Artist.
            let artist = track.artist.isEmpty ? "Unknown artist" : track.artist
            (artist as NSString).draw(
                in: CGRect(x: 80, y: 378, width: 920, height: 38),
                withAttributes: [.font: UIFont.systemFont(ofSize: 28, weight: .regular),
                                 .foregroundColor: UIColor(white: 1, alpha: 0.62),
                                 .paragraphStyle: centerPara])
            // Peach rule.
            cg.setFillColor(peach.cgColor)
            UIBezierPath(roundedRect: CGRect(x: W / 2 - 36, y: 440, width: 72, height: 3),
                         cornerRadius: 1.5).fill()
            // Lyrics, centred.
            let lyricPara = NSMutableParagraphStyle()
            lyricPara.alignment = .center
            lyricPara.lineBreakMode = .byWordWrapping
            lyricPara.lineSpacing = 14
            (body as NSString).draw(
                in: CGRect(x: 90, y: 480, width: 900, height: 700),
                withAttributes: [.font: UIFont.systemFont(ofSize: 30, weight: .regular),
                                 .foregroundColor: UIColor(white: 1, alpha: 0.88),
                                 .paragraphStyle: lyricPara])
            // THEMIS wordmark.
            (("THEMIS") as NSString).draw(
                in: CGRect(x: 80, y: 1270, width: 920, height: 24),
                withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 17, weight: .medium),
                                 .foregroundColor: UIColor(white: 1, alpha: 0.55),
                                 .paragraphStyle: centerPara])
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

/// One card to preview, on the in-app share page.
struct SharePreview: Identifiable {
    enum Kind { case artwork, lyrics }
    let id = UUID()
    let image: UIImage
    let text: String?
    let track: Track
    let kind: Kind
}

/// The in-app share page, like Spotify: the card big in the middle and a
/// row of share targets below it (Copy link, Save image, WhatsApp, Stories,
/// Messages). No system share menu appears at all.
struct SharePreviewView: View {
    let preview: SharePreview
    @StateObject private var share = ShareCenter.shared
    @State private var showMessages = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture { share.preview = nil }
            VStack {
                Spacer()
                VStack(spacing: 0) {
                    Capsule()
                        .fill(Theme.hairline)
                        .frame(width: 36, height: 4)
                        .padding(.top, 10)
                    Image(uiImage: preview.image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: min(UIScreen.main.bounds.width - 120, 300))
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: .black.opacity(0.5), radius: 20, y: 8)
                        .padding(.top, 16)
                    Text(preview.track.title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .padding(.top, 14)
                    Text(preview.track.artist)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                        .padding(.top, 2)
                    // The share targets, like Spotify's row of circles.
                    HStack(spacing: 18) {
                        target("Copy link", .link) { share.copyLink() }
                        target("Save image", .download_outline) { share.savePreviewImage() }
                        target("WhatsApp", .logo_whatsapp) { share.shareToWhatsApp() }
                        target("Stories", .logo_instagram) { share.shareToInstagramStories() }
                        target("Messages", .chatbubble_outline) { showMessages = true }
                    }
                    .padding(.top, 20)
                    if preview.kind == .lyrics, let text = preview.text {
                        Button {
                            UIPasteboard.general.string = text
                            share.notice = "Lyrics copied."
                        } label: {
                            Text("Copy lyrics")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.text)
                                .frame(maxWidth: .infinity)
                                .frame(height: 50)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 20)
                        .padding(.top, 14)
                    }
                    if let notice = share.notice {
                        Text(notice)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.dim)
                            .padding(.top, 12)
                    }
                    Button("Close") { share.preview = nil }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .padding(.top, 6)
                        .padding(.bottom, 8)
                }
                .background(Theme.bg, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .sheet(isPresented: $showMessages) {
            if MFMessageComposeViewController.canSendText() {
                MessageComposer(image: preview.image)
            }
        }
    }

    private func target(_ label: String, _ icon: WebIconName, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                WebIcon(name: icon, size: 22)
                    .foregroundStyle(Theme.text)
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(Theme.surface))
                Text(label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
            }
        }
        .buttonStyle(PressScale())
    }
}

/// The in-app Messages composer, with the card attached.
struct MessageComposer: UIViewControllerRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let vc = MFMessageComposeViewController()
        vc.messageComposeDelegate = context.coordinator
        if let data = image.jpegData(compressionQuality: 0.92) {
            vc.addAttachmentData(data, typeIdentifier: "public.jpeg", filename: "themis-card.jpg")
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: MFMessageComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        func messageComposeViewController(_ controller: MFMessageComposeViewController,
                                          didFinishWith result: MessageComposeResult) {
            controller.dismiss(animated: true)
        }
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
