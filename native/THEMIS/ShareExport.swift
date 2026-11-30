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
    @Published var lyricsPicker: LyricsPickerData?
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
                // Pick the lines first (Spotify-style), then build the
                // card from only the lines chosen. No art is downloaded
                // here, so the picker opens at once.
                lyricsPicker = LyricsPickerData(track: track, text: text)
                ActionCenter.shared.track = nil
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

    /// Copy a link to the song (its YouTube page) to the clipboard.
    func copyLink() {
        guard let videoId = preview?.track.videoId else { return }
        UIPasteboard.general.string = "https://www.youtube.com/watch?v=\(videoId)"
        notice = "Link copied."
    }

    /// Hand the card image to WhatsApp directly (no system share menu).
    /// UIDocumentInteractionController with net.whatsapp.image kept
    /// falling back to the full system share sheet on iOS 26, so this
    /// uses the route WhatsApp documents: put the image on the
    /// pasteboard as net.whatsapp.image, then open whatsapp://app,
    /// which jumps straight into WhatsApp with the image attached.
    func shareToWhatsApp() {
        guard let image = preview?.image,
              let data = image.jpegData(compressionQuality: 0.92) else { return }
        UIPasteboard.general.setData(data, forPasteboardType: "net.whatsapp.image")
        if let url = URL(string: "whatsapp://app"),
           UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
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
extension ShareCenter {
    /// THEMIS peach as a SwiftUI colour (the lyrics picker background).
    nonisolated static var peachSwift: Color { Color(red: 1.0, green: 0.54, blue: 0.36) }

    /// The lyrics card, fast: a solid peach 1080x1350 sheet with the
    /// title, artist and ONLY the lines the user picked. No art is
    /// downloaded and nothing is blurred, so it draws at once.
    nonisolated static func makeLyricsCardFast(track: Track, lines: [String]) -> UIImage? {
        let W: CGFloat = 1080, H: CGFloat = 1350
        let body = lines.map { $0.count > 46 ? String($0.prefix(44)).trimmingCharacters(in: .whitespaces) + "…" : $0 }
            .joined(separator: "\n")
        guard !body.isEmpty else { return nil }
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: W, height: H))
        return renderer.image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(peach.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: W, height: H))
            let titleFont = UIFont.systemFont(ofSize: 44, weight: .bold)
            let artistFont = UIFont.systemFont(ofSize: 30, weight: .medium)
            let bodyFont = UIFont.systemFont(ofSize: 40, weight: .bold)
            let title = track.title as NSString
            let artist = track.artist as NSString
            let para = NSMutableParagraphStyle()
            para.alignment = .left
            para.lineSpacing = 14
            title.draw(in: CGRect(x: 90, y: 110, width: W - 180, height: 60),
                       withAttributes: [.font: titleFont, .foregroundColor: ink,
                                        .paragraphStyle: para])
            artist.draw(in: CGRect(x: 90, y: 175, width: W - 180, height: 44),
                        withAttributes: [.font: artistFont, .foregroundColor: ink.withAlphaComponent(0.75),
                                         .paragraphStyle: para])
            cg.setFillColor(ink.withAlphaComponent(0.55).cgColor)
            cg.fill(CGRect(x: 90, y: 235, width: 72, height: 5))
            (body as NSString).draw(in: CGRect(x: 90, y: 280, width: W - 180, height: H - 420),
                                    withAttributes: [.font: bodyFont, .foregroundColor: ink,
                                                     .paragraphStyle: para])
            let word = "THEMIS" as NSString
            word.draw(in: CGRect(x: 90, y: H - 110, width: 300, height: 40),
                      withAttributes: [.font: UIFont.systemFont(ofSize: 30, weight: .bold),
                                       .foregroundColor: ink.withAlphaComponent(0.8)])
        }
    }
}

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
/// The data for the lyrics picker: the track and its lines.
struct LyricsPickerData: Identifiable {
    let id = UUID()
    let track: Track
    let lines: [String]
    init(track: Track, text: String) {
        self.track = track
        self.lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// Spotify-style lyrics picker: tap lines to select them, Continue
/// builds the card from only the chosen lines.
struct LyricsPickerView: View {
    let data: LyricsPickerData
    @StateObject private var share = ShareCenter.shared
    @State private var selected: Set<Int> = []

    var body: some View {
        ZStack {
            ShareCenter.peachSwift
                .ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Button { share.lyricsPicker = nil } label: {
                        WebIcon(name: .chevron_down, size: 22)
                            .foregroundStyle(.black)
                            .frame(width: 40, height: 40)
                    }
                    .buttonStyle(PlainHit())
                    Spacer()
                    VStack(spacing: 2) {
                        Text("Select lyrics")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.black)
                        Text("\(selected.count) line\(selected.count == 1 ? "" : "s") selected")
                            .font(.system(size: 13))
                            .foregroundStyle(.black.opacity(0.7))
                    }
                    Spacer()
                    Color.clear.frame(width: 40, height: 40)
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(data.lines.enumerated()), id: \.offset) { idx, line in
                            Button {
                                if selected.contains(idx) { selected.remove(idx) }
                                else { selected.insert(idx) }
                            } label: {
                                Text(line)
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundStyle(selected.contains(idx) ? ShareCenter.peachSwift : .black)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 14)
                                    .background(selected.contains(idx) ? Color.black : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(PlainHit())
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 110)
                }
                .scrollDismissesKeyboard(.interactively)
                VStack {
                    Button {
                        let chosen = selected.sorted().map { data.lines[$0] }
                        guard !chosen.isEmpty else { return }
                        if let card = ShareCenter.makeLyricsCardFast(track: data.track, lines: chosen) {
                            let header = "\(data.track.title)\n\(data.track.artist)\n\n"
                            share.preview = SharePreview(image: card, text: header + chosen.joined(separator: "\n"),
                                                         track: data.track, kind: .lyrics)
                        }
                        share.lyricsPicker = nil
                    } label: {
                        Text("Continue")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(selected.isEmpty ? Color.white.opacity(0.45) : Color.white,
                                        in: Capsule())
                    }
                    .buttonStyle(PlainHit())
                    .disabled(selected.isEmpty)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 28)
                }
                .background(ShareCenter.peachSwift)
            }
        }
    }
}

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
                    // The share targets. Brand targets wear their real
                    // colours: WhatsApp green, the Instagram gradient,
                    // iMessage green — the white brand glyph on top is
                    // the real logo, not a handmade outline.
                    HStack(spacing: 18) {
                        target("Copy link", .link) { share.copyLink() }
                        target("Save image", .download_outline) { share.savePreviewImage() }
                        target("WhatsApp", .logo_whatsapp,
                               background: AnyView(Circle().fill(Color(red: 0.145, green: 0.827, blue: 0.400))),
                               foreground: .white) { share.shareToWhatsApp() }
                        target("Stories", .logo_instagram,
                               background: AnyView(Circle().fill(instagramGradient)),
                               foreground: .white) { share.shareToInstagramStories() }
                        target("Messages", .chatbubble_outline,
                               background: AnyView(Circle().fill(Color(red: 0.204, green: 0.780, blue: 0.349))),
                               foreground: .white) { showMessages = true }
                    }
                    .padding(.top, 20)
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

    /// The real Instagram brand gradient (yellow-orange-pink-purple-blue).
    private var instagramGradient: LinearGradient {
        LinearGradient(colors: [
            Color(red: 0.980, green: 0.851, blue: 0.459),
            Color(red: 0.980, green: 0.494, blue: 0.118),
            Color(red: 0.839, green: 0.161, blue: 0.463),
            Color(red: 0.588, green: 0.184, blue: 0.749),
            Color(red: 0.310, green: 0.357, blue: 0.839),
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private func target(_ label: String, _ icon: WebIconName,
                        background: AnyView = AnyView(Circle().fill(Theme.surface)),
                        foreground: Color = Theme.text,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                WebIcon(name: icon, size: 22)
                    .foregroundStyle(foreground)
                    .frame(width: 52, height: 52)
                    .background(background)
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
