import SwiftUI
import UIKit
import CoreImage
import Photos
import MessageUI

/// The links a share carries. The web player opens ?track=<track id> and
/// ?playlist=<playlist id> (app.js `sharedItemDeepLink`), and the taste link
/// comes from the server. One place, so the domain lives in API.base alone.
enum ShareLinks {
    /// Canonical share links: https://playthemis.xyz/s/<kind>?…
    /// (bundle 184, Excel: share/poster links carry the public
    /// domain, not dkit; API base stays dkit, parsers accept both)
    /// The server landing shows the song/artist/playlist/album with
    /// Open in THEMIS (themis://<kind>?…), Play on web and Get the app.
    /// The app parses both the https and themis:// forms (MainTabs
    /// handleDeepLink), so the same link works installed or not.
    /// Universal-link verification needs a stable Apple TeamID +
    /// applinks entitlement, which sideload signing does not have yet;
    /// do not add the entitlement until paid signing lands (it can
    /// break sideload installs). The AASA file is already served.
    static let base = "https://playthemis.xyz"
    /// Server-generated share URLs (taste/blend/collab) still
    /// arrive on the dkit host; present them on playthemis.
    static func publicURL(_ raw: String) -> String {
        raw.replacingOccurrences(of: "https://themis.dkit.name.ng",
                                 with: base)
    }
    private static func link(_ kind: String, _ items: [URLQueryItem]) -> URL? {
        var c = URLComponents(string: "\(base)/s/\(kind)")
        c?.queryItems = items.filter { !($0.value ?? "").isEmpty }
        return c?.url
    }

    static func track(_ track: Track) -> URL? {
        // Short canonical form: /s/track/<videoId> -- the id alone names
        // the song, the landing fills title/artist/artwork server-side.
        // Old long ?title=&artist=&v= links still open (server + parser
        // keep accepting them); only fall back to that form when the
        // track has no usable video id.
        var vid = (track.videoId ?? "").trimmingCharacters(in: .whitespaces)
        for pre in ["ytm:", "yt:"] where vid.hasPrefix(pre) {
            vid = String(vid.dropFirst(pre.count))
        }
        if vid.count >= 6,
           vid.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) {
            return URL(string: "\(base)/s/track/\(vid)")
        }
        return link("track", [URLQueryItem(name: "title", value: track.title),
                              URLQueryItem(name: "artist", value: track.artist)])
    }

    static func artist(name: String) -> URL? {
        link("artist", [URLQueryItem(name: "name", value: name)])
    }

    static func playlist(id: String, name: String = "") -> URL? {
        guard !id.isEmpty else { return nil }
        return link("playlist", [URLQueryItem(name: "id", value: id),
                                 URLQueryItem(name: "name", value: name)])
    }

    static func album(name: String, artist: String) -> URL? {
        link("album", [URLQueryItem(name: "name", value: name),
                       URLQueryItem(name: "artist", value: artist)])
    }
}

/// Share / export. Bundle 187 revamp (Excel Dec 27, Spotify function,
/// THEMIS look), bundle 188 plain sheet (Excel build 187: no Liquid
/// Glass panel/border around the card and targets): Share opens one
/// plain sheet -- card preview, Song /
/// Lyrics poster swipe, targets Copy link / Save / WhatsApp / Stories /
/// Messages / Status. Song card is Excel's pick A full-bleed poster
/// (cover fills the card, gradient, huge title bottom-left); lyrics
/// card speaks the same language. No inset card, no colour dots.
/// Playlist share uses the same sheet with the approved v4 card.
@MainActor
final class ShareCenter: ObservableObject {
    static let shared = ShareCenter()
    @Published var items: [Any]?
    @Published var preview: SharePreview?
    @Published var lyricsPicker: LyricsPickerData?
    @Published var busy = false
    @Published var notice: String?
    /// Copy-link feedback: icon flips to a check + "Copied" briefly.
    @Published var linkCopied = false
    private var copiedReset: Task<Void, Never>?
    /// Save-image feedback, same shape as copy link: check + "Saved".
    @Published var imageSaved = false
    private var savedReset: Task<Void, Never>?
    /// The Wrapped card's colour theme (its designs still recolour).
    @Published var lyricsTheme: CardTheme = .ink
    /// The Wrapped card's current design (swipe the preview to change).
    @Published var wrappedDesign: WrappedDesign = .meshBloom
    /// Bundle 187 song/lyrics poster swipe in the share sheet
    /// (Excel Dec 27: no pill/dots/labels, just a swipe hint).
    enum ShareMode { case song, lyrics, lyricsNew }
    @Published var shareMode: ShareMode = .song
    /// Bundle203: two lyrics export types, swipe between them.
    /// .classic = the old full-bleed poster (unchanged, Excel
    /// kept it Dec 28); .card = the new Spotify-style card
    /// (cover colour ground, cover+title top, bold lines).
    enum LyricsStyle { case classic, card }
    @Published var lyricsStyle: LyricsStyle = .classic

    /// Plain lyrics text by video id, filled in the background when a
    /// track starts so Share lyrics opens at once instead of fetching.
    private var lyricsCache: [String: String] = [:]

    /// Fetch a track's lyrics in the background and cache them. Called
    /// when the track starts; cheap (a few KB) and makes the share picker
    /// instant. No-op when already cached.
    func prefetchLyrics(track: Track) {
        guard let videoId = track.videoId, lyricsCache[videoId] == nil else { return }
        Task {
            guard let payload = try? await API.shared.lyrics(
                videoId: videoId, title: track.title, artist: track.artist,
                durationMs: track.durationMs ?? 0),
                  payload.available,
                  let text = payload.plain?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return }
            self.lyricsCache[videoId] = text
        }
    }

    /// The track's cover already on the device, if any. Tries the sizes
    /// the app already loads (1280 lockscreen, 768 share, 320 low-data)
    /// and returns the first one in the image cache. (10WH) 240 dropped:
    /// it is mqdefault now, and a share card must never render from
    /// row pixels -- a miss downloads 768 instead.
    /// Synchronous and network-free: a miss returns nil, never a download.
    func cachedArt(for track: Track) -> UIImage? {
        for size in [1280, 768, 320] {
            if let url = track.artURL(size: size),
               let image = ImageStore.shared.cachedImage(for: url) {
                return image
            }
        }
        return nil
    }

    /// Card/sheet title: strip upload noise ("- Official Video",
    /// "(Official Audio)", "[Lyric Video]"...) so the card names the
    /// song, not the upload. Excel Dec 27 screenshot card read
    /// "Hello (Smells Like Teen Spirit) - Official Video".
    nonisolated static func cleanShareTitle(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespaces)
        let noise = ["official music video", "official video", "official audio",
                     "official lyric video", "lyric video", "official visualizer",
                     "official visualiser", "music video", "audio only"]
        var changed = true
        while changed {
            changed = false
            let lower = t.lowercased()
            for n in noise {
                for suffix in [" - \(n)", " – \(n)", " (\(n))", " [\(n)]", " (\(n)"] {
                    if lower.hasSuffix(suffix) {
                        t = String(t.dropLast(suffix.count))
                            .trimmingCharacters(in: .whitespaces)
                        changed = true
                    }
                }
            }
        }
        return t.isEmpty ? raw : t
    }

    /// HD cover for export: 1280 fetch, never upscale a small cache
    /// hit into the card. Falls back to any cached art only when the
    /// HD fetch fails (offline share still works, honestly softer).
    func hdArt(for track: Track) async -> UIImage? {
        if let cached = cachedArt(for: track),
           min(cached.cgImage?.width ?? 0, cached.cgImage?.height ?? 0) >= 768 {
            return cached
        }
        if let url = track.artURL(size: 1280),
           let (data, _) = try? await URLSession.shared.data(from: url),
           let art = UIImage(data: data) {
            return art
        }
        return cachedArt(for: track)
    }

    /// THEMIS peach, still used by the toast in MainTabs.
    nonisolated static var peachSwift: Color { Color(red: 1.0, green: 0.54, blue: 0.36) }

    private init() {}

    /// Bundle 187: one Share entry. Opens the plain share sheet
    /// (bundle 188: no glass panel/border) with the full-bleed
    /// poster card; swipe card for lyrics poster. Every Share
    /// entry point calls this directly -- player share button,
    /// ... menu Share row, long-press Share, Discover rail -- so
    /// no entry point detours through the ... menu.
    func shareArtwork(track: Track) {
        guard !busy else { return }
        shareMode = .song
        busy = true
        Task {
            defer { busy = false }
            // Bundle 188: failures toast as well as setting
            // notice. Direct entry points (player share button)
            // have no menu open to show the notice in, so a
            // silent failure would read as a dead button.
            guard let art = await hdArt(for: track) else {
                notice = "Could not load the artwork."
                ToastCenter.shared.show("Could not load the artwork.")
                return
            }
            guard let card = Self.makeArtCard(track: track, art: art) else {
                notice = "Could not make the artwork card."
                ToastCenter.shared.show("Could not make the artwork card.")
                return
            }
            let lines = await lyricLines(for: track)
            preview = SharePreview(image: card, text: nil, track: track,
                                   kind: .artwork, lines: lines, art: art)
            ActionCenter.shared.track = nil
        }
    }

    /// First lyric lines for the lyrics poster, cache first.
    func lyricLines(for track: Track) async -> [String] {
        if let videoId = track.videoId, let text = lyricsCache[videoId] {
            return Array(text.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }.prefix(4))
        }
        guard let videoId = track.videoId,
              let payload = try? await API.shared.lyrics(
                videoId: videoId, title: track.title, artist: track.artist,
                durationMs: track.durationMs ?? 0),
              payload.available,
              let text = payload.plain?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return [] }
        lyricsCache[videoId] = text
        return Array(text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.prefix(4))
    }

    /// Swipe to the other poster: re-render the open card in place,
    /// same full-bleed language. Lyrics with no lines says so,
    /// stays Song.
    func setShareMode(_ mode: ShareMode) {
        guard let p = preview, let track = p.track else { return }
        if mode != .song, p.lines.isEmpty {
            notice = "No lyrics for this one."
            return
        }
        shareMode = mode
        if mode == .lyrics { lyricsStyle = .classic }
        if mode == .lyricsNew { lyricsStyle = .card }
        let image: UIImage?
        switch mode {
        case .song: image = Self.makeArtCard(track: track, art: p.art)
        case .lyrics: image = Self.makeLyricsCard(track: track, lines: p.lines, art: p.art)
        case .lyricsNew: image = Self.makeLyricsCardNew(track: track, lines: p.lines, art: p.art)
        }
        guard let image else { return }
        preview = SharePreview(image: image,
                               text: mode == .song ? nil : p.lines.joined(separator: "\n"),
                               track: track, kind: .artwork, lines: p.lines, art: p.art)
    }

    /// Bundle203 swipe cycle: Song -> Lyrics (old) -> Lyrics
    /// (new) -> Song. Backward runs it in reverse. No lines =
    /// stay on Song (setShareMode says so).
    func cycleShareMode(forward: Bool) {
        let order: [ShareMode] = [.song, .lyrics, .lyricsNew]
        guard let idx = order.firstIndex(of: shareMode) else { return }
        let next = order[(idx + (forward ? 1 : order.count - 1)) % order.count]
        setShareMode(next)
    }

    /// Bundle203: swipe on the picked-lines preview flips the
    /// same lines between the old poster and the new card.
    func toggleLyricsStyle() {
        guard let p = preview, p.kind == .lyrics, let track = p.track else { return }
        lyricsStyle = lyricsStyle == .classic ? .card : .classic
        let image = lyricsStyle == .classic
            ? Self.makeLyricsCard(track: track, lines: p.lines, art: p.art)
            : Self.makeLyricsCardNew(track: track, lines: p.lines, art: p.art)
        guard let image else { return }
        preview = SharePreview(image: image, text: p.text, track: track,
                               kind: .lyrics, lines: p.lines, art: p.art)
    }

    /// Share an artist: the Spine card (cover art + name, readable on
    /// light and dark art) plus a YouTube Music artist search link,
    /// handed straight to the system share sheet. The art comes from the
    /// caller -- the artist page's already-loaded hero art -- and is
    /// only downloaded here when the cache missed.
    /// Presented directly with the shareToWhatsApp pattern (top view
    /// controller): the `items` publisher that shareFromPreview sets has
    /// no subscriber anywhere in the app, so setting it would show
    /// nothing. This presents the same UIActivityViewController the
    /// track share is documented to open.

    func shareArtist(name: String, art: UIImage?, artURL: URL?) {
        guard !busy else { return }
        if let art,
           let card = Self.makeArtistCard(artist: name, art: art) {
            presentArtistShare(card: card, name: name)
            return
        }
        busy = true
        Task {
            defer { busy = false }
            var fetched = art
            if fetched == nil, let url = artURL,
               let (data, _) = try? await URLSession.shared.data(from: url),
               let image = UIImage(data: data) {
                fetched = image
            }
            guard let card = Self.makeArtistCard(artist: name, art: fetched) else {
                notice = "Could not make the artist card."
                return
            }
            presentArtistShare(card: card, name: name)
        }
    }

    /// The artist share sheet: the card image plus the artist link as
    /// a first-class URL item. The link used to ride inside a plain
    /// String ("NAME on THEMIS\n<link>"), which receiving apps may
    /// drop or show as dead text -- the user reported the link never
    /// arrived. A URL activity item is treated as a tappable link by
    /// Messages, WhatsApp and Mail. The card itself carries the artist
    /// name. There is no artist deep-link scheme in the app (artists
    /// open in-app), so the link is the YouTube Music artist search --
    /// the same fallback copyLink uses when a track has no video id.
    private func presentArtistShare(card: UIImage, name: String) {
        guard let vc = topViewController() else { return }
        var items: [Any] = [card]
        if let link = ShareLinks.artist(name: name) {
            items.append(link)
        }
        let sheet = UIActivityViewController(
            activityItems: items,
            applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = vc.view
        sheet.popoverPresentationController?.sourceRect = CGRect(
            x: vc.view.bounds.midX, y: vc.view.bounds.midY, width: 0, height: 0)
        vc.present(sheet, animated: true)
    }

    /// A shareable Wrapped card, built from this listener's own plays
    /// (the Recap in Profile). Rendered once, then shown in the same
    /// preview + Save / Share flow as the other cards.
    func shareWrapped(wrapped: WrappedPayload, title: String) {
        guard !busy else { return }
        // Bundle199: gradient first, never Ink by default. The
        // period title (Daily/Weekly/Monthly/Yearly Wrapped) is
        // stored on the preview so design swipes keep it.
        wrappedDesign = .meshBloom
        lyricsTheme = WrappedDesign.meshBloom.defaultTheme
        guard let card = Self.makeWrappedCard(wrapped: wrapped, theme: lyricsTheme, design: wrappedDesign, title: title) else {
            notice = "Could not make the Wrapped card."
            return
        }
        preview = SharePreview(image: card, text: nil, track: nil, kind: .wrapped, lines: [], art: nil, wrapped: wrapped, wrappedTitle: title)
    }

    /// Bundle189: lyrics-page share. Opens the line picker
    /// (multi-select, up to 6) with the line playing now already
    /// picked, then Continue builds the full-bleed lyrics poster
    /// and lands on the usual share sheet targets. This had no
    /// caller before -- the player share button always opened
    /// the song poster, even over the lyrics page.
    func shareLyrics(track: Track) {
        guard !busy else { return }
        lyricsStyle = .classic
        // Prefetched when the track started: open the picker at once.
        if let videoId = track.videoId, let text = lyricsCache[videoId] {
            lyricsPicker = LyricsPickerData(track: track, text: text,
                                            initialLine: Player.shared.currentLyricLine)
            ActionCenter.shared.track = nil
            // Fetch the cover into the cache while the user picks lines,
            // so Continue finds it and renders at once.
            if let url = track.artURL(size: 1280) { ImageStore.shared.warm(url) }
            return
        }
        busy = true
        Task {
            defer { busy = false }
            guard let videoId = track.videoId else {
                notice = "No lyrics for this one."
                ToastCenter.shared.show("No lyrics for this one.")
                return
            }
            do {
                let payload = try await API.shared.lyrics(
                    videoId: videoId, title: track.title, artist: track.artist,
                    durationMs: track.durationMs ?? 0)
                let text = (payload.plain ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard payload.available, !text.isEmpty else {
                    notice = payload.label ?? "No lyrics for this one."
                    ToastCenter.shared.show(notice ?? "No lyrics for this one.")
                    return
                }
                lyricsCache[videoId] = text
                // Pick the lines first, then build the card from only the
                // lines chosen. No art is downloaded here, so the picker
                // opens at once.
                lyricsPicker = LyricsPickerData(track: track, text: text,
                                                initialLine: Player.shared.currentLyricLine)
                ActionCenter.shared.track = nil
                if let url = track.artURL(size: 1280) { ImageStore.shared.warm(url) }
            } catch {
                notice = "Could not load the lyrics."
                ToastCenter.shared.show("Could not load the lyrics.")
            }
        }
    }

    /// Swipe the Wrapped preview to change its design: forward cycles
    /// to the next design, backward to the previous one. The design
    /// brings its own default colours.
    func cycleWrappedDesign(forward: Bool) {
        guard let p = preview, p.kind == .wrapped, let wrapped = p.wrapped else { return }
        let all = WrappedDesign.allCases
        guard let idx = all.firstIndex(of: wrappedDesign) else { return }
        let next = all[(idx + (forward ? 1 : all.count - 1)) % all.count]
        wrappedDesign = next
        // Keep the user's chosen colour: the design and the colour are
        // independent. Resetting to the design's default here is what
        // made the Wrapped card only ever show black or cream.
        let title = p.wrappedTitle ?? Self.wrappedPeriodTitle(days: wrapped.days)
        guard let image = Self.makeWrappedCard(wrapped: wrapped, theme: lyricsTheme, design: next, title: title) else { return }
        preview = SharePreview(image: image, text: p.text, track: p.track, kind: p.kind, lines: p.lines, art: p.art, wrapped: wrapped, wrappedTitle: title, playlistName: p.playlistName, playlistLink: p.playlistLink)
    }

    /// The top view controller, for presenting a UIKit share controller.
    private func topViewController() -> UIViewController? {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let window = scene.windows.first(where: { $0.isKeyWindow }) else { return nil }
        var vc = window.rootViewController
        while let presented = vc?.presentedViewController { vc = presented }
        return vc
    }

    /// Copy a link to the song on THEMIS (the web player, opened at that
    /// track). The YouTube page is not a THEMIS share: it hands the
    /// receiver off to another app. A track with no shareable id falls
    /// back to the YouTube Music search it always used, and always
    /// confirms.
    func copyLink() {
        // Wrapped cards have no track: copy the site link instead of
        // silently doing nothing (Excel Dec25: tap, no feedback).
        let link = preview?.playlistLink ?? preview?.track.flatMap { ShareLinks.track($0) } ?? API.base
        UIPasteboard.general.string = link.absoluteString
        notice = "Link copied."
        linkCopied = true
        copiedReset?.cancel()
        copiedReset = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled { self?.linkCopied = false }
        }
    }

    /// Share a playlist: the name as text plus its THEMIS link, through the
    /// system sheet. Same shape as the track share, no new service.
    func sharePlaylist(id: String, name: String) {
        guard let vc = topViewController(), let link = ShareLinks.playlist(id: id, name: name) else { return }
        let sheet = UIActivityViewController(
            activityItems: [name, link],
            applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = vc.view
        sheet.popoverPresentationController?.sourceRect = CGRect(
            x: vc.view.bounds.midX, y: vc.view.bounds.midY, width: 0, height: 0)
        vc.present(sheet, animated: true)
    }


    /// Playlist share art v4 (Excel approved, bundle 186): 1080x1920,
    /// full-bleed single cover (custom cover, else first track) filling
    /// the top half crop-fill and fading to black, black lower half,
    /// huge playlist name overlapping the fade, grey meta line, the
    /// top-4 tracks as a numbered text-only list with hairlines,
    /// vertical letterspaced THEMIS down the right edge and
    /// playthemis.xyz bottom-left. No grey/rounded card, no collage.
    /// Cover source is fetched at 1280 and only ever downscaled:
    /// a decoded cover under 768px on either side is skipped for the
    /// next candidate rather than upscaled.
    nonisolated static func makePlaylistCard(name: String, owner: String?,
                                             count: Int, minutes: Int,
                                             topTracks: [(title: String, artist: String)],
                                             art: UIImage?) -> UIImage? {
        let W: CGFloat = 1080, H: CGFloat = 1920
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1 // exact 1080x1920 px, never device-scale upscale
        return UIGraphicsImageRenderer(size: CGSize(width: W, height: H),
                                       format: format).image { ctx in
            let cg = ctx.cgContext
            UIColor.black.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: W, height: H))

            // Cover: full-bleed top half, crop-fill, fading to black.
            let coverH: CGFloat = H / 2
            if let art {
                let scale = max(W / art.size.width, coverH / art.size.height)
                let w = art.size.width * scale, h = art.size.height * scale
                cg.saveGState()
                cg.clip(to: CGRect(x: 0, y: 0, width: W, height: coverH))
                art.draw(in: CGRect(x: (W - w) / 2, y: (coverH - h) / 2,
                                    width: w, height: h))
                cg.restoreGState()
                let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: [UIColor.black.withAlphaComponent(0).cgColor,
                                               UIColor.black.cgColor] as CFArray,
                                      locations: [0, 1])!
                cg.saveGState()
                cg.clip(to: CGRect(x: 0, y: 0, width: W, height: coverH))
                cg.drawLinearGradient(fade,
                                      start: CGPoint(x: 0, y: coverH * 0.42),
                                      end: CGPoint(x: 0, y: coverH),
                                      options: [.drawsAfterEndLocation])
                cg.restoreGState()
            }

            let left: CGFloat = 72
            let textW: CGFloat = 864 // leaves the right edge for THEMIS
            let trunc = NSMutableParagraphStyle()
            trunc.lineBreakMode = .byTruncatingTail
            trunc.alignment = .left

            // Huge name, left, overlapping the fade. Shrink until it
            // fits two lines.
            let displayName = name.isEmpty ? "Playlist" : name
            var nameSize: CGFloat = 118
            var nameFont = UIFont.systemFont(ofSize: nameSize, weight: .heavy)
            var nameAttrs: [NSAttributedString.Key: Any] = [
                .font: nameFont, .foregroundColor: UIColor.white,
                .paragraphStyle: trunc]
            var nameRect = (displayName as NSString).boundingRect(
                with: CGSize(width: textW, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: nameAttrs, context: nil)
            while nameSize > 60, nameRect.height > 252 {
                nameSize -= 6
                nameFont = UIFont.systemFont(ofSize: nameSize, weight: .heavy)
                nameAttrs[.font] = nameFont
                nameRect = (displayName as NSString).boundingRect(
                    with: CGSize(width: textW, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: nameAttrs, context: nil)
            }
            let nameY: CGFloat = 786
            let nameH = ceil(nameRect.height)
            (displayName as NSString).draw(
                in: CGRect(x: left, y: nameY, width: textW, height: nameH + 8),
                withAttributes: nameAttrs)

            // Meta: Playlist by <owner> \u{00B7} N songs \u{00B7} duration
            // (owner omitted when not available).
            let duration = minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m"
                                         : "\(minutes)m"
            let songs = count == 1 ? "1 song" : "\(count) songs"
            let ownerName = (owner ?? "").trimmingCharacters(in: .whitespaces)
            let meta = ownerName.isEmpty
                ? "Playlist \u{00B7} \(songs) \u{00B7} \(duration)"
                : "Playlist by \(ownerName) \u{00B7} \(songs) \u{00B7} \(duration)"
            let metaY = nameY + nameH + 30
            (meta as NSString).draw(
                in: CGRect(x: left, y: metaY, width: textW, height: 52),
                withAttributes: [.font: UIFont.systemFont(ofSize: 40, weight: .medium),
                                 .foregroundColor: UIColor(white: 0.62, alpha: 1),
                                 .paragraphStyle: trunc])

            // Top 4 tracks, text only: 01-04, title white, artist
            // grey, hairline between rows.
            var rowY = metaY + 120
            let rowH: CGFloat = 140
            for (i, track) in topTracks.prefix(4).enumerated() {
                (String(format: "%02d", i + 1) as NSString).draw(
                    at: CGPoint(x: left, y: rowY + 6),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 36, weight: .semibold),
                                     .foregroundColor: UIColor(white: 0.45, alpha: 1)])
                (track.title as NSString).draw(
                    in: CGRect(x: left + 104, y: rowY, width: textW - 104, height: 56),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 46, weight: .semibold),
                                     .foregroundColor: UIColor.white,
                                     .paragraphStyle: trunc])
                (track.artist as NSString).draw(
                    in: CGRect(x: left + 104, y: rowY + 64, width: textW - 104, height: 46),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 36, weight: .regular),
                                     .foregroundColor: UIColor(white: 0.58, alpha: 1),
                                     .paragraphStyle: trunc])
                rowY += rowH
                if i < min(topTracks.count, 4) - 1 {
                    cg.setFillColor(UIColor.white.withAlphaComponent(0.14).cgColor)
                    cg.fill(CGRect(x: left, y: rowY - 18, width: textW, height: 2))
                }
            }

            // Vertical letterspaced THEMIS on the right edge.
            cg.saveGState()
            cg.translateBy(x: W - 54, y: H - 108)
            cg.rotate(by: -.pi / 2)
            ("THEMIS" as NSString).draw(
                at: CGPoint(x: 0, y: 0),
                withAttributes: [.font: UIFont.systemFont(ofSize: 32, weight: .bold),
                                 .foregroundColor: UIColor.white.withAlphaComponent(0.9),
                                 .kern: 16])
            cg.restoreGState()

            ("playthemis.xyz" as NSString).draw(
                at: CGPoint(x: left, y: H - 100),
                withAttributes: [.font: UIFont.systemFont(ofSize: 34, weight: .regular),
                                 .foregroundColor: UIColor(white: 0.55, alpha: 1)])
        }
    }

    func sharePlaylistArt(id: String, name: String, tracks: [Track], saveOnly: Bool,
                          owner: String? = nil, coverURL: URL? = nil) {
        guard !busy, !tracks.isEmpty else { return }
        busy = true
        Task {
            defer { busy = false }
            // Single cover: custom cover first, then tracks in order.
            // 1280 HD fetch; skip anything decoded under 768px (pixel
            // size, either side) so the card only ever downscales.
            var candidates: [URL] = []
            if let coverURL { candidates.append(coverURL) }
            for track in tracks.prefix(8) {
                if let url = track.artURL(size: 1280),
                   !candidates.contains(url) { candidates.append(url) }
            }
            var art: UIImage?
            for url in candidates {
                guard let (data, _) = try? await URLSession.shared.data(from: url),
                      let img = UIImage(data: data) else { continue }
                let pxW = img.cgImage?.width ?? Int(img.size.width * img.scale)
                let pxH = img.cgImage?.height ?? Int(img.size.height * img.scale)
                guard min(pxW, pxH) >= 768 else { continue }
                art = img
                break
            }
            let minutes = tracks.reduce(0) { $0 + ($1.durationMs ?? 0) } / 60000
            let topTracks = tracks.prefix(4).map { (title: $0.title, artist: $0.artist) }
            guard let card = Self.makePlaylistCard(name: name, owner: owner,
                                                   count: tracks.count,
                                                   minutes: minutes,
                                                   topTracks: Array(topTracks),
                                                   art: art) else {
                notice = "Could not make the playlist card."; return
            }
            if saveOnly {
                UIImageWriteToSavedPhotosAlbum(card, nil, nil, nil)
                notice = "Saved."
                return
            }
            // Bundle 187: same share sheet as songs (plain since
            // bundle 188), v4 card preview + targets below. No
            // system sheet first.
            shareMode = .song
            preview = SharePreview(image: card, text: nil, track: nil,
                                   kind: .playlist, lines: [], art: art,
                                   playlistName: name,
                                   playlistLink: ShareLinks.playlist(id: id, name: name))
        }
    }

    /// WhatsApp export: system share sheet, card image only.
    ///
    /// Since WhatsApp iOS 25.22.83 the share sheet carries a
    /// dedicated "My Status" entry (WhatsApp's own share
    /// extension) that routes the image straight into WhatsApp's
    /// status editor, instead of the old Forward-to picker.
    /// That picker is the route that posted to ALL contacts on
    /// 2026-12-19, ignoring the "My contacts except..."
    /// exclusions, so it must not be used for Status: no
    /// .wai / net.whatsapp.image document handoff, and in the
    /// sheet the user taps "My Status", not "WhatsApp"
    /// (WhatsApp -> My Status is the old picker again).
    ///
    /// Image only, deliberately: no text and no link item.
    /// "My Status" is a photo/video entry; extra items risk
    /// WhatsApp treating the share as a chat share and hiding
    /// it. The card itself carries title, artist and the
    /// THEMIS wordmark. (Copy link stays its own button.)
    ///
    /// iOS gives no way to pre-target, reorder or exclude
    /// another app's extension, and WhatsApp exposes no
    /// audience parameter, so this cannot force the tap or
    /// pass the exclusion list. Whether the editor reached
    /// this way shows and honours the saved Status audience
    /// is UNPROVEN until the phone test in
    /// themis-whatsapp-status-route/REPORT.md passes
    /// (editor audience label + excluded-contact check).
    /// Do not claim exclusions are safe before that.
    ///
    /// Fallback stays small and already on screen: the
    /// "Save image" target beside this button (and Save to
    /// Photos inside the sheet) for posting manually from
    /// Updates > Add status.
    /// WhatsApp chat: card + link through the system sheet (user
    /// picks WhatsApp, then the chat). Status is shareToWhatsApp
    /// below: image only, for the "My Status" entry.
    func shareToWhatsAppChat() {
        // Bundle201 (Excel): image + link TOGETHER. Bundle195
        // opened whatsapp://send?text=<link>, which can only
        // carry text -- the card image was lost and WhatsApp
        // got the link alone. The system sheet hands WhatsApp
        // the image attachment with the link as its caption;
        // the user picks WhatsApp, then the chat. (Status
        // stays shareToWhatsApp below: image only, for the
        // "My Status" entry and its audience rules.)
        guard let preview, let vc = topViewController() else { return }
        var items: [Any] = [preview.image]
        if let link = preview.playlistLink ?? preview.track.flatMap({ ShareLinks.track($0) }) {
            items.append(link)
        }
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = vc.view
        sheet.popoverPresentationController?.sourceRect = CGRect(
            x: vc.view.bounds.midX, y: vc.view.bounds.midY, width: 0, height: 0)
        vc.present(sheet, animated: true)
    }

    func shareToWhatsApp() {
        guard let image = preview?.image, let vc = topViewController() else { return }
        if let url = URL(string: "whatsapp://app"),
           !UIApplication.shared.canOpenURL(url) {
            notice = "WhatsApp is not installed. Use Save image, then post it from Updates > Add status."
            return
        }
        let sheet = UIActivityViewController(
            activityItems: [image],
            applicationActivities: nil)
        // Built-in activities only; third-party extensions
        // (WhatsApp / My Status included) cannot be excluded.
        // Save to Photos is kept as the in-sheet fallback.
        sheet.excludedActivityTypes = [
            .mail, .message, .assignToContact,
            .addToReadingList, .markupAsPDF, .print,
        ]
        sheet.popoverPresentationController?.sourceView = vc.view
        sheet.popoverPresentationController?.sourceRect = CGRect(
            x: vc.view.bounds.midX, y: vc.view.bounds.midY, width: 0, height: 0)
        vc.present(sheet, animated: true)
    }

    /// Hand the card to Instagram Stories directly (no system share menu).
    func shareToInstagramStories() {
        guard let image = preview?.image,
              let data = image.jpegData(compressionQuality: 0.92) else { return }
        var item: [String: Any] = ["com.instagram.sharedSticker.backgroundImage": data]
        if let link = preview?.playlistLink ?? preview?.track.flatMap({ ShareLinks.track($0) }) {
            item["com.instagram.sharedSticker.contentURL"] = link.absoluteString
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
        // Bundle201: playlist cards carry their link too --
        // image + link together on every target, WhatsApp
        // included (was track-only, so a playlist share was
        // image-only here and link-only on the WhatsApp row).
        if let link = preview.playlistLink
            ?? preview.track.flatMap({ ShareLinks.track($0) }) {
            shareItems.append(link)
        }
        items = shareItems
    }

    /// From the preview page: write the card to Photos.
    func savePreviewImage() {
        guard let image = preview?.image else { return }
        imageSaved = false
        savedReset?.cancel()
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
                    if success {
                        self.imageSaved = true
                        self.savedReset?.cancel()
                        self.savedReset = Task { [weak self] in
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            if !Task.isCancelled { self?.imageSaved = false }
                        }
                    }
                }
            }
        }
    }
}

/// A card colour pair. The palette is the build spec's six pairs; the
/// first colour is the background, the second the ink.
struct CardTheme: Equatable {
    let name: String
    let bg: UIColor
    let fg: UIColor
    var bgColor: Color { Color(bg) }
    var fgColor: Color { Color(fg) }
    static let paper = CardTheme(name: "Paper",
        bg: UIColor(red: 0xF1 / 255, green: 0xEA / 255, blue: 0xDA / 255, alpha: 1),
        fg: UIColor(red: 0x11 / 255, green: 0x11 / 255, blue: 0x11 / 255, alpha: 1))
    static let ink = CardTheme(name: "Ink",
        bg: UIColor(red: 0x11 / 255, green: 0x11 / 255, blue: 0x11 / 255, alpha: 1),
        fg: UIColor(red: 0xF1 / 255, green: 0xEA / 255, blue: 0xDA / 255, alpha: 1))
    static let terracotta = CardTheme(name: "Terracotta",
        bg: UIColor(red: 0xC8 / 255, green: 0x45 / 255, blue: 0x2B / 255, alpha: 1),
        fg: UIColor(red: 0xF6 / 255, green: 0xEE / 255, blue: 0xDF / 255, alpha: 1))
    static let cobalt = CardTheme(name: "Cobalt",
        bg: UIColor(red: 0x2B / 255, green: 0x4B / 255, blue: 0xC9 / 255, alpha: 1),
        fg: UIColor(red: 0xF1 / 255, green: 0xEA / 255, blue: 0xDA / 255, alpha: 1))
    static let sage = CardTheme(name: "Sage",
        bg: UIColor(red: 0xA9 / 255, green: 0xB7 / 255, blue: 0x9A / 255, alpha: 1),
        fg: UIColor(red: 0x14 / 255, green: 0x21 / 255, blue: 0x0F / 255, alpha: 1))
    static let blush = CardTheme(name: "Blush",
        bg: UIColor(red: 0xE7 / 255, green: 0xC3 / 255, blue: 0xC0 / 255, alpha: 1),
        fg: UIColor(red: 0x2A / 255, green: 0x12 / 255, blue: 0x10 / 255, alpha: 1))
    static let all: [CardTheme] = [.paper, .ink, .terracotta, .cobalt, .sage, .blush]
}

extension ShareCenter {
    /// Anton, the condensed display font, bundled in the app. Falls back
    /// to a condensed system bold if the bundled font is ever missing.
    nonisolated static func antonFont(size: CGFloat) -> UIFont {
        if let f = UIFont(name: "Anton-Regular", size: size) { return f }
        if let f = UIFont(name: "HelveticaNeue-CondensedBold", size: size) { return f }
        return UIFont.systemFont(ofSize: size, weight: .black)
    }

    /// Bundle199 (Excel Dec 28): gradient-first Wrapped designs.
    /// Cycle order: Mesh Bloom+, Signal Waves, Heat, Liquid,
    /// Receipt, Ink last. The old cream/framed/minimal/spine and
    /// muted 2-stop mesh designs are gone. Receipt is Wrapped-only;
    /// the song/lyrics poster export is unchanged.
    enum WrappedDesign: CaseIterable {
        case meshBloom, signalWaves, heat, liquid, receipt, ink
        var name: String {
            switch self {
            case .meshBloom: return "Mesh Bloom+"
            case .signalWaves: return "Signal Waves"
            case .heat: return "Heat"
            case .liquid: return "Liquid"
            case .receipt: return "Receipt"
            case .ink: return "Ink"
            }
        }
        var defaultTheme: CardTheme {
            switch self {
            case .receipt: return .paper
            case .meshBloom, .signalWaves, .heat, .liquid, .ink: return .ink
            }
        }
    }

    /// Period name from the window length, so no caller can ever
    /// fall back to a generic title: 1 = Daily, 7 = Weekly,
    /// 30 = Monthly, 365 = Yearly Wrapped.
    nonisolated static func wrappedPeriodTitle(days: Int) -> String {
        switch days {
        case 1: return "Daily Wrapped"
        case 2...7: return "Weekly Wrapped"
        case 8...31: return "Monthly Wrapped"
        default: return "Yearly Wrapped"
        }
    }

    /// Date-range sub line, e.g. "28 DEC 2026 · 1 DAY" or
    /// "22–28 DEC 2026 · 7 DAYS".
    nonisolated static func wrappedDateRange(days: Int) -> String {
        let span = max(1, days)
        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -(span - 1), to: end) ?? end
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "d MMM yyyy"
        let endText = fmt.string(from: end).uppercased()
        if span == 1 {
            return "\(endText)  ·  1 DAY"
        }
        let cal = Calendar.current
        let sameMonth = cal.isDate(start, equalTo: end, toGranularity: .month)
        let startText: String
        if sameMonth {
            fmt.dateFormat = "d"
            startText = fmt.string(from: start)
        } else {
            fmt.dateFormat = cal.isDate(start, equalTo: end, toGranularity: .year) ? "d MMM" : "d MMM yyyy"
            startText = fmt.string(from: start).uppercased()
        }
        return "\(startText) – \(endText)  ·  \(span) DAYS"
    }

    nonisolated static func uiColor(_ hex: UInt32, alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    nonisolated static func drawLinear(_ cg: CGContext, colors: [UIColor],
                                       locations: [CGFloat],
                                       start: CGPoint, end: CGPoint) {
        guard let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                    colors: colors.map { $0.cgColor } as CFArray,
                                    locations: locations) else { return }
        cg.drawLinearGradient(grad, start: start, end: end, options: [])
    }

    nonisolated static func drawBloom(_ cg: CGContext, color: UIColor,
                                      center: CGPoint, radius: CGFloat,
                                      alpha: CGFloat) {
        guard let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                    colors: [color.withAlphaComponent(alpha).cgColor,
                                             color.withAlphaComponent(0).cgColor] as CFArray,
                                    locations: [0, 1]) else { return }
        cg.drawRadialGradient(grad, startCenter: center, startRadius: 0,
                              endCenter: center, endRadius: radius, options: [])
    }

    /// Deterministic grain so every render of a design matches.
    nonisolated static func drawGrain(_ cg: CGContext, W: CGFloat, H: CGFloat) {
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func next() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((seed >> 33) % 10000) / 10000
        }
        for _ in 0..<2600 {
            let white = next() > 0.5
            cg.setFillColor(UIColor(white: white ? 1 : 0, alpha: 0.05).cgColor)
            cg.fill(CGRect(x: next() * W, y: next() * H, width: 2, height: 2))
        }
    }

    nonisolated static func drawWrappedBackground(_ cg: CGContext,
                                                  design: WrappedDesign,
                                                  theme: CardTheme,
                                                  W: CGFloat, H: CGFloat) {
        switch design {
        case .meshBloom:
            // Saturated multi-stop mesh, three blooms, grain.
            drawLinear(cg, colors: [uiColor(0x1B0F4B), uiColor(0x6D28D9),
                                    uiColor(0xDB2777), uiColor(0xF97316)],
                       locations: [0, 0.38, 0.72, 1],
                       start: CGPoint(x: 0, y: 0), end: CGPoint(x: W, y: H))
            drawBloom(cg, color: uiColor(0x14B8A6), center: CGPoint(x: W * 0.12, y: H * 0.10), radius: W * 0.75, alpha: 0.75)
            drawBloom(cg, color: uiColor(0xEC4899), center: CGPoint(x: W * 0.88, y: H * 0.22), radius: W * 0.80, alpha: 0.70)
            drawBloom(cg, color: uiColor(0xF59E0B), center: CGPoint(x: W * 0.55, y: H * 0.98), radius: W * 0.85, alpha: 0.65)
            drawGrain(cg, W: W, H: H)
        case .signalWaves:
            // Concentric contour bands from the top-right corner
            // over a dark ground; the list panel stays quiet.
            cg.setFillColor(uiColor(0x050B1F).cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: W, height: H))
            let bands: [UIColor] = [uiColor(0x22D3EE), uiColor(0x2DD4BF),
                                    uiColor(0x818CF8), uiColor(0xE879F9),
                                    uiColor(0x38BDF8)]
            let center = CGPoint(x: W * 1.02, y: -H * 0.04)
            for i in 0..<26 {
                let r = CGFloat(90 + i * 72)
                cg.setStrokeColor(bands[i % bands.count].withAlphaComponent(0.55).cgColor)
                cg.setLineWidth(30)
                cg.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r * 0.82,
                                            width: r * 2, height: r * 1.64))
            }
            drawBloom(cg, color: uiColor(0x0EA5E9), center: CGPoint(x: W * 0.15, y: H * 0.92), radius: W * 0.7, alpha: 0.45)
            drawGrain(cg, W: W, H: H)
        case .heat:
            // Pink -> coral -> orange -> amber, gradient as atmosphere.
            drawLinear(cg, colors: [uiColor(0xEC4899), uiColor(0xF43F5E),
                                    uiColor(0xFB7185), uiColor(0xF97316),
                                    uiColor(0xFBBF24)],
                       locations: [0, 0.30, 0.52, 0.78, 1],
                       start: CGPoint(x: 0, y: 0), end: CGPoint(x: W * 0.35, y: H))
            drawBloom(cg, color: uiColor(0xFDE68A), center: CGPoint(x: W * 0.82, y: H * 0.08), radius: W * 0.75, alpha: 0.55)
            drawBloom(cg, color: uiColor(0xBE123C), center: CGPoint(x: W * 0.05, y: H * 0.95), radius: W * 0.8, alpha: 0.55)
            drawGrain(cg, W: W, H: H)
        case .liquid:
            // Iridescent thermal fluid: deep base, coloured blooms,
            // thick translucent sine waves running through.
            drawLinear(cg, colors: [uiColor(0x0B0620), uiColor(0x312E81),
                                    uiColor(0x701A75)],
                       locations: [0, 0.55, 1],
                       start: CGPoint(x: 0, y: 0), end: CGPoint(x: W, y: H))
            drawBloom(cg, color: uiColor(0x22D3EE), center: CGPoint(x: W * 0.18, y: H * 0.16), radius: W * 0.8, alpha: 0.70)
            drawBloom(cg, color: uiColor(0xE879F9), center: CGPoint(x: W * 0.85, y: H * 0.38), radius: W * 0.85, alpha: 0.65)
            drawBloom(cg, color: uiColor(0xA3E635), center: CGPoint(x: W * 0.30, y: H * 0.88), radius: W * 0.75, alpha: 0.45)
            let waveColors: [UIColor] = [uiColor(0x67E8F9), uiColor(0xF0ABFC),
                                         uiColor(0xFDE68A), uiColor(0x6EE7B7),
                                         uiColor(0x93C5FD)]
            for i in 0..<5 {
                let baseY = H * (0.14 + CGFloat(i) * 0.19)
                let amp = CGFloat(46 + i * 12)
                let path = CGMutablePath()
                path.move(to: CGPoint(x: -40, y: baseY))
                var x: CGFloat = -40
                while x <= W + 40 {
                    let t = (x + 40) / (W + 80)
                    let y = baseY + sin(t * .pi * 2.2 + CGFloat(i) * 1.3) * amp
                    path.addLine(to: CGPoint(x: x, y: y))
                    x += 24
                }
                cg.addPath(path)
                cg.setStrokeColor(waveColors[i].withAlphaComponent(0.30).cgColor)
                cg.setLineWidth(64)
                cg.setLineCap(.round)
                cg.strokePath()
            }
            drawGrain(cg, W: W, H: H)
        case .receipt:
            cg.setFillColor(uiColor(0x141414).cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: W, height: H))
        case .ink:
            cg.setFillColor(theme.bg.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: W, height: H))
        }
    }

    /// Receipt design (Wrapped only): cream paper, torn zigzag
    /// edges, monospace, THEMIS header, date/order, top tracks as
    /// items with plays as the amount, dashed rules, TOTAL
    /// minutes, barcode, thank-you line. Own drawing code.
    nonisolated static func drawWrappedReceipt(_ cg: CGContext,
                                               wrapped: WrappedPayload,
                                               title: String,
                                               W: CGFloat, H: CGFloat) {
        let paper = uiColor(0xF7F1E3)
        let ink = uiColor(0x1A1712)
        let dim = uiColor(0x6B6252)
        let left: CGFloat = 150, right: CGFloat = W - 150
        let textW = right - left
        // Paper with torn top/bottom edges.
        let top: CGFloat = 56, bottom: CGFloat = H - 56
        let tooth: CGFloat = 22
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 90, y: top + tooth))
        var x: CGFloat = 90
        var up = true
        while x < W - 90 {
            x = min(x + tooth, W - 90)
            path.addLine(to: CGPoint(x: x, y: up ? top : top + tooth))
            up.toggle()
        }
        path.addLine(to: CGPoint(x: W - 90, y: bottom - tooth))
        x = W - 90
        up = true
        while x > 90 {
            x = max(x - tooth, 90)
            path.addLine(to: CGPoint(x: x, y: up ? bottom : bottom - tooth))
            up.toggle()
        }
        path.closeSubpath()
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: 14), blur: 30,
                     color: UIColor.black.withAlphaComponent(0.55).cgColor)
        cg.addPath(path)
        cg.setFillColor(paper.cgColor)
        cg.fillPath()
        cg.restoreGState()

        func mono(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont {
            UIFont.monospacedSystemFont(ofSize: size, weight: weight)
        }
        func centered(_ text: String, y: CGFloat, size: CGFloat,
                      weight: UIFont.Weight = .regular, color: UIColor = ink,
                      kern: CGFloat = 0) {
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            (text as NSString).draw(
                in: CGRect(x: left, y: y, width: textW, height: size * 1.5),
                withAttributes: [.font: mono(size, weight), .foregroundColor: color,
                                 .kern: kern, .paragraphStyle: para])
        }
        func rule(_ y: CGFloat) {
            cg.saveGState()
            cg.setStrokeColor(dim.cgColor)
            cg.setLineWidth(2)
            cg.setLineDash(phase: 0, lengths: [9, 7])
            cg.move(to: CGPoint(x: left, y: y))
            cg.addLine(to: CGPoint(x: right, y: y))
            cg.strokePath()
            cg.restoreGState()
        }
        func row(_ label: String, _ amount: String, y: CGFloat,
                 size: CGFloat = 31, weight: UIFont.Weight = .regular,
                 color: UIColor = ink) {
            let trunc = NSMutableParagraphStyle()
            trunc.lineBreakMode = .byTruncatingTail
            (label as NSString).draw(
                in: CGRect(x: left, y: y, width: textW - 150, height: size * 1.4),
                withAttributes: [.font: mono(size, weight), .foregroundColor: color,
                                 .paragraphStyle: trunc])
            let para = NSMutableParagraphStyle()
            para.alignment = .right
            (amount as NSString).draw(
                in: CGRect(x: right - 150, y: y, width: 150, height: size * 1.4),
                withAttributes: [.font: mono(size, weight), .foregroundColor: color,
                                 .paragraphStyle: para])
        }

        var y: CGFloat = 104
        centered("THEMIS", y: y, size: 58, weight: .bold, kern: 14); y += 74
        centered(title.uppercased(), y: y, size: 37, weight: .bold, kern: 3); y += 52
        centered(wrappedDateRange(days: wrapped.days), y: y, size: 26, color: dim); y += 36
        centered("ORDER #\(wrapped.days)-\(wrapped.plays)", y: y, size: 26, color: dim); y += 42
        rule(y); y += 24
        row("ITEM", "PLAYS", y: y, size: 25, weight: .bold, color: dim); y += 42
        for (i, track) in wrapped.topTracks.prefix(5).enumerated() {
            row("\(i + 1)  \(cleanShareTitle(track.title))",
                track.playCount.map { "\($0)" } ?? "—", y: y)
            y += 38
            row("   \(track.artist)", "", y: y, size: 23, color: dim)
            y += 34
        }
        rule(y); y += 24
        row("TOP ARTIST", "PLAYS", y: y, size: 25, weight: .bold, color: dim); y += 42
        for artist in wrapped.topArtists.prefix(3) {
            row(artist.name, "\(artist.plays)", y: y)
            y += 38
        }
        rule(y); y += 26
        row("PLAYS", "\(wrapped.plays)", y: y, size: 29); y += 40
        row("ARTISTS", "\(wrapped.uniqueArtists)", y: y, size: 29); y += 40
        row("TOTAL MINUTES", "\(wrapped.minutes)", y: y, size: 36, weight: .bold); y += 58
        rule(y); y += 28
        // Barcode: bar widths from the receipt's own numbers.
        let digits = "\(wrapped.plays)\(wrapped.minutes)\(wrapped.uniqueArtists)\(wrapped.days)"
        var bx = W / 2 - 190
        cg.setFillColor(ink.cgColor)
        for ch in digits {
            let d = CGFloat(ch.wholeNumberValue ?? 0)
            let bw = 3 + d * 1.6
            cg.fill(CGRect(x: bx, y: y, width: bw, height: 68))
            bx += bw + 5 + (d.truncatingRemainder(dividingBy: 3)) * 2
            if bx > W / 2 + 180 { break }
        }
        y += 88
        centered("thank you for listening", y: y, size: 28); y += 42
        centered("playthemis.xyz", y: y, size: 26, color: dim)
    }

    nonisolated static func makeWrappedCard(wrapped: WrappedPayload, theme: CardTheme, design: WrappedDesign = .meshBloom, title: String) -> UIImage? {
        let W: CGFloat = 1080, H: CGFloat = 1350
        // 10WH PR2: card size is pixels; pin scale=1 or a 3x phone
        // renders 3240x4050 (50 MiB) for a 1080px card.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: W, height: H), format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            drawWrappedBackground(cg, design: design, theme: theme, W: W, H: H)
            if design == .receipt {
                drawWrappedReceipt(cg, wrapped: wrapped, title: title, W: W, H: H)
                return
            }
            let fg: UIColor = design == .ink ? theme.fg : .white
            let dim = fg.withAlphaComponent(0.82)
            // Quiet dark centre behind the lists on gradient designs.
            if design != .ink {
                let panel = UIBezierPath(roundedRect: CGRect(x: 56, y: 300, width: W - 112, height: 855),
                                         cornerRadius: 36)
                cg.setFillColor(UIColor.black.withAlphaComponent(0.30).cgColor)
                cg.addPath(panel.cgPath)
                cg.fillPath()
            }
            // Period title, big Anton, shrunk to fit one line.
            let titleText = title.uppercased()
            var titleSize: CGFloat = 168
            var titleFont = antonFont(size: titleSize)
            while titleSize > 88,
                  (titleText as NSString).size(withAttributes: [.font: titleFont]).width > 928 {
                titleSize -= 4
                titleFont = antonFont(size: titleSize)
            }
            (titleText as NSString).draw(
                in: CGRect(x: 76, y: 62, width: 928, height: 190),
                withAttributes: [.font: titleFont, .foregroundColor: fg])
            // Bundle203: date spacing -- tracking cut (0.22
            // stretched the range apart) and the line dropped
            // clear of the Anton title's descenders.
            (wrappedDateRange(days: wrapped.days) as NSString).draw(
                in: CGRect(x: 80, y: 250, width: 920, height: 32),
                withAttributes: [.font: UIFont.systemFont(ofSize: 23, weight: .semibold),
                                 .foregroundColor: dim, .kern: 23 * 0.08])
            // Stats: plays / minutes / artists. Heat blows the
            // minutes numeral up, Wrapped-2023 style.
            let stats: [(String, String)] = [
                ("\(wrapped.plays)", "PLAYS"),
                ("\(wrapped.minutes)", "MINUTES"),
                ("\(wrapped.uniqueArtists)", "ARTISTS"),
            ]
            for (i, stat) in stats.enumerated() {
                let x = CGFloat(88 + i * 322)
                let big = design == .heat && i == 1
                (stat.0 as NSString).draw(
                    in: CGRect(x: x, y: big ? 326 : 350, width: 310, height: 110),
                    withAttributes: [.font: UIFont.systemFont(ofSize: big ? 94 : 64, weight: .bold),
                                     .foregroundColor: fg])
                (stat.1 as NSString).draw(
                    in: CGRect(x: x, y: 448, width: 300, height: 26),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 20, weight: .semibold),
                                     .foregroundColor: dim, .kern: 20 * 0.25])
            }
            let trunc = NSMutableParagraphStyle()
            trunc.lineBreakMode = .byTruncatingTail
            let rightPara = NSMutableParagraphStyle()
            rightPara.alignment = .right
            // Top artists.
            ("TOP ARTISTS" as NSString).draw(
                in: CGRect(x: 88, y: 515, width: 920, height: 28),
                withAttributes: [.font: UIFont.systemFont(ofSize: 22, weight: .bold),
                                 .foregroundColor: dim, .kern: 22 * 0.2])
            for (i, artist) in wrapped.topArtists.prefix(5).enumerated() {
                let y = CGFloat(555 + i * 50)
                ("\(i + 1).  \(artist.name)" as NSString).draw(
                    in: CGRect(x: 88, y: y, width: 700, height: 40),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 30, weight: .semibold),
                                     .foregroundColor: fg, .paragraphStyle: trunc])
                ("\(artist.plays) plays" as NSString).draw(
                    in: CGRect(x: 792, y: y + 4, width: 200, height: 32),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 24, weight: .regular),
                                     .foregroundColor: dim, .paragraphStyle: rightPara])
            }
            // Top tracks.
            ("TOP TRACKS" as NSString).draw(
                in: CGRect(x: 88, y: 835, width: 920, height: 28),
                withAttributes: [.font: UIFont.systemFont(ofSize: 22, weight: .bold),
                                 .foregroundColor: dim, .kern: 22 * 0.2])
            for (i, track) in wrapped.topTracks.prefix(5).enumerated() {
                let y = CGFloat(875 + i * 50)
                ("\(i + 1).  \(cleanShareTitle(track.title)) — \(track.artist)" as NSString).draw(
                    in: CGRect(x: 88, y: y, width: 904, height: 40),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 30, weight: .semibold),
                                     .foregroundColor: fg, .paragraphStyle: trunc])
            }
            // Footer.
            ("THEMIS" as NSString).draw(
                in: CGRect(x: 80, y: 1246, width: 300, height: 32),
                withAttributes: [.font: UIFont.systemFont(ofSize: 25, weight: .bold),
                                 .foregroundColor: fg, .kern: 25 * 0.3])
            ("playthemis.xyz" as NSString).draw(
                in: CGRect(x: 700, y: 1250, width: 300, height: 30),
                withAttributes: [.font: UIFont.systemFont(ofSize: 23, weight: .medium),
                                 .foregroundColor: dim, .paragraphStyle: rightPara])
        }
    }

    /// Relative luminance of a colour (WCAG), 0 = black, 1 = white.
    nonisolated static func relativeLuminance(of color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return 0 }
        func lin(_ c: CGFloat) -> CGFloat { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    /// WCAG contrast ratio between two luminances.
    nonisolated static func contrastRatio(_ l1: CGFloat, _ l2: CGFloat) -> CGFloat {
        let hi = max(l1, l2), lo = min(l1, l2)
        return (hi + 0.05) / (lo + 0.05)
    }

    /// The preferred colour when it reads on the background (contrast
    /// >= 3, the large-text bar), else whichever of black / white
    /// contrasts best against it.
    nonisolated static func readableColor(preferred: UIColor, on background: UIColor) -> UIColor {
        readableColor(preferred: preferred, onLuminance: relativeLuminance(of: background))
    }

    nonisolated static func readableColor(preferred: UIColor, onLuminance bgLum: CGFloat) -> UIColor {
        if contrastRatio(relativeLuminance(of: preferred), bgLum) >= 3 { return preferred }
        return contrastRatio(1, bgLum) >= contrastRatio(0, bgLum) ? .white : .black
    }

    /// Average brightness (0..1) of the artwork behind `region` (card
    /// coordinates). The art is rendered aspect-fill into a 42x54
    /// thumbnail with the same math the card uses, then the pixels under
    /// the region are averaged. The mean of the three colour bytes is
    /// channel-order free, so it cannot misread a BGRA bitmap. Cheap
    /// and exact enough to tell a cream cover from a black one.
    nonisolated static func sampledLuminance(of art: UIImage, artRect: CGRect,
                                             drawRect: CGRect, region: CGRect) -> CGFloat {
        let bw = 42, bh = 54
        let k = CGFloat(bw) / artRect.width
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let thumb = UIGraphicsImageRenderer(size: CGSize(width: bw, height: bh), format: format).image { _ in
            art.draw(in: CGRect(x: drawRect.minX * k, y: drawRect.minY * k,
                                width: drawRect.width * k, height: drawRect.height * k))
        }
        guard let cg = thumb.cgImage,
              let providerData = cg.dataProvider?.data as Data?,
              cg.bitsPerComponent == 8, cg.bitsPerPixel >= 24 else { return 0.5 }
        let bytesPerPixel = cg.bitsPerPixel / 8
        let bytesPerRow = cg.bytesPerRow
        let x0 = max(0, Int((region.minX * k).rounded(.down)))
        let x1 = min(bw, Int((region.maxX * k).rounded(.up)))
        let y0 = max(0, Int((region.minY * k).rounded(.down)))
        let y1 = min(bh, Int((region.maxY * k).rounded(.up)))
        guard x1 > x0, y1 > y0 else { return 0.5 }
        var total: CGFloat = 0
        var count: CGFloat = 0
        providerData.withUnsafeBytes { (ptr: UnsafeRawBufferPointer) in
            guard let base = ptr.baseAddress else { return }
            for y in y0..<y1 {
                for x in x0..<x1 {
                    let off = y * bytesPerRow + x * bytesPerPixel
                    let r = CGFloat(base.load(fromByteOffset: off, as: UInt8.self))
                    let g = CGFloat(base.load(fromByteOffset: off + 1, as: UInt8.self))
                    let b = CGFloat(base.load(fromByteOffset: off + 2, as: UInt8.self))
                    total += (r + g + b) / 3 / 255
                    count += 1
                }
            }
        }
        guard count > 0 else { return 0.5 }
        return total / count
    }

    /// Figtree for export cards (mock A was set in Figtree), system
    /// fallback at the same weight if registration ever misses.
    nonisolated static func figtreeFont(size: CGFloat,
                                        weight: UIFont.Weight) -> UIFont {
        _ = FigtreeEmbedded.registerOnce
        let name: String
        switch weight {
        case .medium: name = "Figtree-Medium"
        case .bold, .heavy, .black, .semibold: name = "Figtree-Bold"
        default: name = "Figtree-Regular"
        }
        return UIFont(name: name, size: size)
            ?? UIFont.systemFont(ofSize: size, weight: weight)
    }

    /// The song card (bundle 187, Excel pick A full-bleed poster):
    /// 1080x1350, cover fills the whole card crop-fill, black
    /// gradient up from the bottom, THEMIS top-left, huge clean
    /// title bottom-left, artist, playthemis.xyz. No inset card,
    /// no colour field, no dots -- not Spotify's card.
    nonisolated static func makeArtCard(track: Track, art: UIImage?) -> UIImage? {
        makePosterCard(title: cleanShareTitle(track.title),
                       caption: track.artist, art: art)
    }

    /// Artist card, same poster language: name, "ON THEMIS".
    nonisolated static func makeArtistCard(artist: String, art: UIImage?) -> UIImage? {
        makePosterCard(title: artist, caption: "ON THEMIS", art: art)
    }

    /// Full-bleed cover + bottom gradient shared by song, artist
    /// and lyrics cards. Gradient: 620pt tall (lyrics taller),
    /// black alpha to 245/255 at the foot, ease pow 1.5 -- the
    /// exact curve of the approved mock.
    nonisolated static func drawPosterBase(cg: CGContext, W: CGFloat,
                                           H: CGFloat, art: UIImage?,
                                           gradientH: CGFloat = 620) {
        cg.setFillColor(UIColor.black.cgColor)
        cg.fill(CGRect(x: 0, y: 0, width: W, height: H))
        if let art {
            let scale = max(W / art.size.width, H / art.size.height)
            let w = art.size.width * scale, h = art.size.height * scale
            cg.saveGState()
            cg.clip(to: CGRect(x: 0, y: 0, width: W, height: H))
            art.draw(in: CGRect(x: (W - w) / 2, y: (H - h) / 2,
                                width: w, height: h))
            cg.restoreGState()
        }
        cg.saveGState()
        cg.clip(to: CGRect(x: 0, y: H - gradientH, width: W, height: gradientH))
        let strips = 62
        for i in 0..<strips {
            let t = CGFloat(i) / CGFloat(strips - 1)
            cg.setFillColor(UIColor.black
                .withAlphaComponent(245.0 / 255.0 * pow(t, 1.5)).cgColor)
            cg.fill(CGRect(x: 0, y: H - gradientH + gradientH * CGFloat(i) / CGFloat(strips),
                           width: W, height: gradientH / CGFloat(strips) + 1))
        }
        cg.restoreGState()
        ("T H E M I S" as NSString).draw(
            at: CGPoint(x: 64, y: 56),
            withAttributes: [.font: figtreeFont(size: 36, weight: .bold),
                             .foregroundColor: UIColor.white,
                             .shadow: posterShadow()])
        ("playthemis.xyz" as NSString).draw(
            at: CGPoint(x: 64, y: H - 72),
            withAttributes: [.font: figtreeFont(size: 32, weight: .medium),
                             .foregroundColor: UIColor(white: 0.65, alpha: 1)])
    }

    nonisolated static func posterShadow() -> NSShadow {
        let sh = NSShadow()
        sh.shadowColor = UIColor.black.withAlphaComponent(0.55)
        sh.shadowBlurRadius = 12
        sh.shadowOffset = CGSize(width: 0, height: 2)
        return sh
    }

    /// Wrap/shrink title like the mock: start 104, up to 3 lines
    /// in 952pt, shrink 6pt steps. Returns font + measured height.
    nonisolated static func posterTitle(_ title: String, width: CGFloat,
                                        start: CGFloat = 104,
                                        maxLines: Int = 3) -> (UIFont, CGFloat) {
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byWordWrapping
        var size = start
        while size > 40 {
            let font = figtreeFont(size: size, weight: .bold)
            let rect = (title as NSString).boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font, .paragraphStyle: para], context: nil)
            if rect.height <= font.lineHeight * CGFloat(maxLines) + 4 {
                return (font, ceil(rect.height))
            }
            size -= 6
        }
        let font = figtreeFont(size: size, weight: .bold)
        return (font, font.lineHeight * CGFloat(maxLines))
    }

    nonisolated static func makePosterCard(title: String, caption: String,
                                           art: UIImage?) -> UIImage? {
        let W: CGFloat = 1080, H: CGFloat = 1350
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: W, height: H),
                                       format: format).image { ctx in
            drawPosterBase(cg: ctx.cgContext, W: W, H: H, art: art)
            let left: CGFloat = 64, textW: CGFloat = W - 128
            let display = title.isEmpty ? "Untitled" : title
            let (font, titleH) = posterTitle(display, width: textW)
            let para = NSMutableParagraphStyle()
            para.lineBreakMode = .byWordWrapping
            let titleY = H - 150 - titleH - 84
            (display as NSString).draw(
                in: CGRect(x: left, y: titleY, width: textW, height: titleH + 8),
                withAttributes: [.font: font, .foregroundColor: UIColor.white,
                                 .paragraphStyle: para, .shadow: posterShadow()])
            let trunc = NSMutableParagraphStyle()
            trunc.lineBreakMode = .byTruncatingTail
            ((caption.isEmpty ? "Unknown artist" : caption) as NSString).draw(
                in: CGRect(x: left, y: titleY + titleH + 22, width: textW, height: 58),
                withAttributes: [.font: figtreeFont(size: 46, weight: .medium),
                                 .foregroundColor: UIColor(white: 0.86, alpha: 1),
                                 .paragraphStyle: trunc, .shadow: posterShadow()])
        }
    }

    /// Lyrics card, same full-bleed poster language as the song
    /// card: cover fills 1080x1350, taller gradient, chosen lines
    /// huge bottom-left, clean title + artist under, THEMIS
    /// top-left, playthemis.xyz. No inset, no colour field.
    nonisolated static func makeLyricsCard(track: Track, lines: [String],
                                           art: UIImage?) -> UIImage? {
        let W: CGFloat = 1080, H: CGFloat = 1350
        // Bundle189: up to 6 picked lines (was 4); the size loop
        // below shrinks the type until they fit the poster.
        let clean = Array(lines.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.prefix(6))
        guard !clean.isEmpty else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: W, height: H),
                                       format: format).image { ctx in
            drawPosterBase(cg: ctx.cgContext, W: W, H: H, art: art,
                           gradientH: 980)
            let left: CGFloat = 64, textW: CGFloat = W - 128
            let para = NSMutableParagraphStyle()
            para.lineBreakMode = .byWordWrapping
            para.lineSpacing = 10
            let body = clean.joined(separator: "\n")
            var size: CGFloat = 72
            var font = figtreeFont(size: size, weight: .bold)
            var rect = (body as NSString).boundingRect(
                with: CGSize(width: textW, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font, .paragraphStyle: para], context: nil)
            while size > 40, rect.height > 560 {
                size -= 6
                font = figtreeFont(size: size, weight: .bold)
                rect = (body as NSString).boundingRect(
                    with: CGSize(width: textW, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: [.font: font, .paragraphStyle: para], context: nil)
            }
            let bodyH = ceil(rect.height)
            let metaY = H - 150 - 84
            (body as NSString).draw(
                in: CGRect(x: left, y: metaY - bodyH - 36, width: textW,
                           height: bodyH + 8),
                withAttributes: [.font: font, .foregroundColor: UIColor.white,
                                 .paragraphStyle: para, .shadow: posterShadow()])
            let trunc = NSMutableParagraphStyle()
            trunc.lineBreakMode = .byTruncatingTail
            let title = cleanShareTitle(track.title.isEmpty ? "Untitled" : track.title)
            (title as NSString).draw(
                in: CGRect(x: left, y: metaY, width: textW, height: 52),
                withAttributes: [.font: figtreeFont(size: 42, weight: .bold),
                                 .foregroundColor: UIColor.white,
                                 .paragraphStyle: trunc, .shadow: posterShadow()])
            ((track.artist.isEmpty ? "Unknown artist" : track.artist) as NSString).draw(
                in: CGRect(x: left, y: metaY + 54, width: textW, height: 48),
                withAttributes: [.font: figtreeFont(size: 38, weight: .medium),
                                 .foregroundColor: UIColor(white: 0.86, alpha: 1),
                                 .paragraphStyle: trunc, .shadow: posterShadow()])
        }
    }
}

extension ShareCenter {
    /// Bundle206 lyrics export, inverted B (Excel approved,
    /// lyrics-b-inverted.png measured 1080x1350): black/white
    /// ink card -- THEMIS top-left, lyrics huge at the top,
    /// small square cover bottom-left with title/artist beside
    /// it. Replaces the Bundle203 Spotify-style colour-ground
    /// card; the classic full-bleed poster (makeLyricsCard)
    /// stays as the other swipe. No art = ink square with the
    /// title initial, layout unchanged.
    nonisolated static func makeLyricsCardNew(track: Track, lines: [String],
                                              art: UIImage?) -> UIImage? {
        let W: CGFloat = 1080, H: CGFloat = 1350
        let clean = Array(lines.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.prefix(6))
        guard !clean.isEmpty else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: W, height: H),
                                       format: format).image { ctx in
            let cg = ctx.cgContext
            // Mock ground #0A0A0C, white ink throughout.
            cg.setFillColor(uiColor(0x0A0A0C).cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: W, height: H))
            let left: CGFloat = 72, textW: CGFloat = W - 144
            ("T H E M I S" as NSString).draw(
                at: CGPoint(x: left, y: 64),
                withAttributes: [.font: figtreeFont(size: 36, weight: .bold),
                                 .foregroundColor: UIColor.white])
            // Lyrics at the top, shrunk until they fit above
            // the bottom cover row (cover top at H - 240).
            let para = NSMutableParagraphStyle()
            para.lineBreakMode = .byWordWrapping
            para.lineSpacing = 4
            let body = clean.joined(separator: "\n")
            var size: CGFloat = 76
            var font = figtreeFont(size: size, weight: .bold)
            var rect = (body as NSString).boundingRect(
                with: CGSize(width: textW, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font, .paragraphStyle: para], context: nil)
            while size > 42, rect.height > 840 {
                size -= 6
                font = figtreeFont(size: size, weight: .bold)
                rect = (body as NSString).boundingRect(
                    with: CGSize(width: textW, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: [.font: font, .paragraphStyle: para], context: nil)
            }
            (body as NSString).draw(
                in: CGRect(x: left, y: 190, width: textW,
                           height: ceil(rect.height) + 8),
                withAttributes: [.font: font, .foregroundColor: UIColor.white,
                                 .paragraphStyle: para])
            // Small square cover bottom-left (168, mock-measured),
            // hairline white edge, centre-cropped square.
            let cover: CGFloat = 168
            let coverRect = CGRect(x: left, y: H - 72 - cover,
                                   width: cover, height: cover)
            let coverPath = UIBezierPath(roundedRect: coverRect,
                                         cornerRadius: 16)
            if let art, let cgArt = art.cgImage {
                cg.saveGState()
                cg.addPath(coverPath.cgPath); cg.clip()
                let iw = CGFloat(cgArt.width), ih = CGFloat(cgArt.height)
                let side = min(iw, ih)
                if let cropped = cgArt.cropping(to: CGRect(
                    x: (iw - side) / 2, y: (ih - side) / 2,
                    width: side, height: side)) {
                    UIImage(cgImage: cropped).draw(in: coverRect)
                }
                cg.restoreGState()
            } else {
                cg.setFillColor(uiColor(0x16161A).cgColor)
                cg.addPath(coverPath.cgPath); cg.fillPath()
                let title0 = cleanShareTitle(track.title)
                if let letter = title0.trimmingCharacters(in: .whitespaces).first {
                    let s = String(letter).uppercased() as NSString
                    let f = figtreeFont(size: 64, weight: .bold)
                    let r = s.size(withAttributes: [.font: f])
                    s.draw(at: CGPoint(x: coverRect.midX - r.width / 2,
                                       y: coverRect.midY - r.height / 2),
                           withAttributes: [.font: f,
                                            .foregroundColor: UIColor.white
                                                .withAlphaComponent(0.35)])
                }
            }
            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.85).cgColor)
            cg.setLineWidth(2)
            cg.addPath(coverPath.cgPath); cg.strokePath()
            // Title/artist beside the cover, vertically centred
            // on it (mock: title x278, block centre = cover centre).
            let trunc = NSMutableParagraphStyle()
            trunc.lineBreakMode = .byTruncatingTail
            let metaX = left + cover + 38
            let metaW = W - metaX - 72
            let title = cleanShareTitle(track.title.isEmpty ? "Untitled" : track.title)
            (title as NSString).draw(
                in: CGRect(x: metaX, y: coverRect.minY + 28,
                           width: metaW, height: 58),
                withAttributes: [.font: figtreeFont(size: 46, weight: .bold),
                                 .foregroundColor: UIColor.white,
                                 .paragraphStyle: trunc])
            ((track.artist.isEmpty ? "Unknown artist" : track.artist) as NSString).draw(
                in: CGRect(x: metaX, y: coverRect.minY + 94,
                           width: metaW, height: 50),
                withAttributes: [.font: figtreeFont(size: 38, weight: .medium),
                                 .foregroundColor: UIColor(white: 0.65, alpha: 1),
                                 .paragraphStyle: trunc])
        }
    }

}

/// One card to preview, on the in-app share page. `lines` and `art` are
/// kept so the poster swipe can re-render in place.
struct SharePreview: Identifiable {
    enum Kind { case artwork, lyrics, wrapped, playlist }
    let id = UUID()
    var image: UIImage
    let text: String?
    let track: Track?
    let kind: Kind
    let lines: [String]
    let art: UIImage?
    let wrapped: WrappedPayload?
    let wrappedTitle: String?
    let playlistName: String?
    let playlistLink: URL?

    init(image: UIImage, text: String?, track: Track?, kind: Kind,
         lines: [String], art: UIImage?, wrapped: WrappedPayload? = nil,
         wrappedTitle: String? = nil,
         playlistName: String? = nil, playlistLink: URL? = nil) {
        self.image = image
        self.text = text
        self.track = track
        self.kind = kind
        self.lines = lines
        self.art = art
        self.wrapped = wrapped
        self.wrappedTitle = wrappedTitle
        self.playlistName = playlistName
        self.playlistLink = playlistLink
    }
}

/// The data for the lyrics picker: the track and its lines.
struct LyricsPickerData: Identifiable {
    let id = UUID()
    let track: Track
    let lines: [String]
    /// The line playing now, pre-picked so Continue is one tap
    /// away and neighbours are easy to add. Matched by text, so
    /// a repeated chorus line picks its first occurrence -- the
    /// poster reads the same either way.
    let initialSelected: Int?
    init(track: Track, text: String, initialLine: String? = nil) {
        self.track = track
        self.lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let needle = initialLine?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.initialSelected = (needle?.isEmpty == false)
            ? lines.firstIndex(of: needle ?? "") : nil
    }
}

/// Concept 1 picker: a clean iOS sheet, not the old peach one. Cancel
/// top-left, "Share lyrics" centred, "Choose lines" with a subtitle,
/// tap lines to select (primary with a 4 pt left bar and a 16% grey
/// fill), Continue at the bottom in the thumb zone, disabled until a
/// line is picked. A light haptic fires on each tap.
/// Bundle189: true multi-select, up to 6 lines in any order (the
/// poster prints them in song order), the line playing now
/// pre-picked and scrolled into view, one neat 20pt side grid.
/// Modal exception: no dock over the picker or the poster sheet.
struct LyricsPickerView: View {
    let data: LyricsPickerData
    @StateObject private var share = ShareCenter.shared
    @State private var selected: Set<Int>

    init(data: LyricsPickerData) {
        self.data = data
        _selected = State(initialValue: data.initialSelected.map { [$0] } ?? [])
    }

    private static let maxLines = 6

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                Text("Choose lines")
                    .font(.system(size: 26, weight: .bold, design: .default))
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                Text("Tap lines in order — one passage, up to \(Self.maxLines) lines (\(selected.count) picked). \(data.track.title) · \(data.track.artist)")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(data.lines.enumerated()), id: \.offset) { idx, line in
                            Button {
                                Haptics.light()
                                // Bundle203 ordered contiguous
                                // selector: lines must run in song
                                // order as one block. Tapping the
                                // line right before/after the block
                                // extends it (up to 6); any other
                                // tap -- inside the block or out of
                                // order -- clears the pick to just
                                // the tapped line, so the poster
                                // always reads as one passage.
                                if let lo = selected.min(), let hi = selected.max(),
                                   (idx == lo - 1 || idx == hi + 1),
                                   selected.count < Self.maxLines {
                                    selected.insert(idx)
                                } else {
                                    selected = [idx]
                                }
                            } label: {
                                HStack(spacing: 0) {
                                    if selected.contains(idx) {
                                        Color.primary
                                            .frame(width: 4)
                                            .clipShape(RoundedRectangle(cornerRadius: 2))
                                            .padding(.trailing, 10)
                                    }
                                    Text(line)
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(selected.contains(idx) ? .primary : .secondary)
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if selected.contains(idx) {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(.primary)
                                            .padding(.leading, 10)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                                .background(selected.contains(idx) ? Color.primary.opacity(0.16) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(PlainHit())
                            .id(idx)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 24)
                }
                .onAppear {
                    // Open on the line playing now, centred, so
                    // adding its neighbours needs no scrolling.
                    if let idx = data.initialSelected {
                        proxy.scrollTo(idx, anchor: .center)
                    }
                }
                }
                Button {
                    let chosen = selected.sorted().map { data.lines[$0] }
                    guard !chosen.isEmpty else { return }
                    // The cover was warmed into the image cache when the
                    // picker opened, so this is a cache hit and the card
                    // renders at once. No download, no "Making the card...".
                    let art = share.cachedArt(for: data.track)
                    if let card = ShareCenter.makeLyricsCard(track: data.track, lines: chosen, art: art) {
                        let header = "\(data.track.title)\n\(data.track.artist)\n\n"
                        share.preview = SharePreview(image: card, text: header + chosen.joined(separator: "\n"),
                                                     track: data.track, kind: .lyrics, lines: chosen, art: art)
                    }
                    share.lyricsPicker = nil
                } label: {
                    Text(selected.isEmpty ? "Continue" : "Continue · \(selected.count) \(selected.count == 1 ? "line" : "lines")")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(selected.isEmpty ? Color.secondary.opacity(0.35) : Color.white,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PlainHit())
                .disabled(selected.isEmpty)
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { share.lyricsPicker = nil }
                }
                ToolbarItem(placement: .principal) {
                    Text("Share lyrics").font(.system(size: 17, weight: .semibold))
                }
            }
        }
        // (1.17do) Same finite width cap as the queue and "..."
        // sheets: the picker is a custom overlay, so the system does
        // not cap its width and long titles stretched it past the
        // screen.
        .frame(maxWidth: UIScreen.main.bounds.width)
    }
}

struct SharePreviewView: View {
    let preview: SharePreview
    @StateObject private var share = ShareCenter.shared
    @State private var showMessages = false

    private var captionTitle: String {
        if let name = preview.playlistName { return name }
        if let track = preview.track { return ShareCenter.cleanShareTitle(track.title) }
        if let title = preview.wrappedTitle { return title }
        if let wrapped = preview.wrapped {
            return ShareCenter.wrappedPeriodTitle(days: wrapped.days)
        }
        return "THEMIS"
    }
    private var captionSub: String {
        if preview.kind == .playlist { return "Playlist · playthemis.xyz" }
        if preview.kind == .wrapped, let wrapped = preview.wrapped {
            return ShareCenter.wrappedDateRange(days: wrapped.days)
        }
        return preview.track?.artist ?? "THEMIS"
    }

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
                    // Card preview, sharp edges like the exported
                    // poster -- no inset rounding, no colour dots.
                    Image(uiImage: preview.image)
                        .resizable()
                        .scaledToFit()
                        .frame(height: preview.kind == .playlist ? 380 : 330)
                        .shadow(color: .black.opacity(0.5), radius: 20, y: 8)
                        .padding(.top, 16)
                        .gesture(
                            DragGesture(minimumDistance: 30)
                                .onEnded { value in
                                    guard abs(value.translation.width) > 30 else { return }
                                    let forward = value.translation.width < 0
                                    switch preview.kind {
                                    case .wrapped:
                                        share.cycleWrappedDesign(forward: forward)
                                    case .artwork:
                                        // Bundle203: Song -> Lyrics
                                        // old -> Lyrics new -> Song.
                                        share.cycleShareMode(forward: forward)
                                    case .lyrics:
                                        // Picked lines: swipe flips
                                        // old poster <-> new card.
                                        share.toggleLyricsStyle()
                                    default:
                                        break
                                    }
                                }
                        )
                    if preview.kind == .wrapped {
                        Text("Design · \(share.wrappedDesign.name) — swipe the card to change")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.dim)
                            .padding(.top, 14)
                    }
                    // Song / Lyrics posters: swipe the card. No
                    // pill, no dots, no Song/Lyrics labels -- just
                    // tell them to swipe (Excel Dec 27).
                    if preview.kind == .artwork || preview.kind == .lyrics {
                        Text(preview.kind == .lyrics
                             ? (share.lyricsStyle == .classic
                                ? "Swipe for the new card" : "Swipe for the classic poster")
                             : (share.shareMode == .song
                                ? "Swipe for lyrics"
                                : share.shareMode == .lyrics
                                ? "Swipe for the new card" : "Swipe for song"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.dim)
                            .padding(.top, 14)
                    }
                    Text(captionTitle)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .padding(.top, 12)
                        .padding(.horizontal, 16)
                    Text(captionSub)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                        .padding(.top, 2)
                    // Targets: Copy link / Save / WhatsApp / Stories /
                    // Messages / Status. Brand glyphs real assets.
                    HStack(spacing: 8) {
                        target(share.linkCopied ? "Copied" : "Copy link", share.linkCopied ? .checkmark : .link) { share.copyLink() }
                        target(share.imageSaved ? "Saved" : "Save", share.imageSaved ? .checkmark : .download_outline) { share.savePreviewImage() }
                        brandTarget("WhatsApp", "WhatsAppGlyph",
                               background: AnyView(Circle().fill(Color(red: 0.145, green: 0.827, blue: 0.400))),
                               foreground: .white) { share.shareToWhatsAppChat() }
                        brandTarget("Stories", "InstagramGlyph",
                               background: AnyView(Circle().fill(instagramGradient)),
                               foreground: .white) { share.shareToInstagramStories() }
                        target("Messages", .chatbubble_outline,
                               background: AnyView(Circle().fill(Color(red: 0.204, green: 0.780, blue: 0.349))),
                               foreground: .white) { showMessages = true }
                        brandTarget("Status", "WhatsAppGlyph",
                               background: AnyView(Circle().fill(Color(red: 0.145, green: 0.827, blue: 0.400))),
                               foreground: .white) { share.shareToWhatsApp() }
                    }
                    .padding(.top, 18)
                    .padding(.horizontal, 8)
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
                .frame(maxWidth: UIScreen.main.bounds.width - 24)
                // Bundle 188 (Excel build 187): plain sheet. No
                // Liquid Glass panel and no border/hairline
                // around the card, swipe hint and targets --
                // they sit on the plain Theme.bg sheet ground in
                // both Glass and Classic. The ... menu keeps its
                // glass header row (TrackActions); glass lives
                // there only, not here.
                .background(Theme.bg,
                            in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .sheet(isPresented: $showMessages) {
            if MFMessageComposeViewController.canSendText() {
                MessageComposer(image: preview.image,
                                body: (preview.playlistLink
                                       ?? preview.track.flatMap { ShareLinks.track($0) })?.absoluteString)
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

    /// A share target whose glyph is a real brand asset image (the
    /// official Instagram / WhatsApp glyph in Assets.xcassets), not a
    /// hand-drawn WebIcon path. Same layout as target() below.
    private func brandTarget(_ label: String, _ imageName: String,
                             background: AnyView = AnyView(Circle().fill(Theme.surface)),
                             foreground: Color = Theme.text,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(imageName)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 22, height: 22)
                    .foregroundStyle(foreground)
                    .frame(width: 48, height: 48)
                    .background(background)
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
            }
        }
        .buttonStyle(PressScale())
    }

    private func target(_ label: String, _ icon: WebIconName,
                        background: AnyView = AnyView(Circle().fill(Theme.surface)),
                        foreground: Color = Theme.text,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                WebIcon(name: icon, size: 22)
                    .foregroundStyle(foreground)
                    .frame(width: 48, height: 48)
                    .background(background)
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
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
    var body: String? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let vc = MFMessageComposeViewController()
        vc.messageComposeDelegate = context.coordinator
        if let body { vc.body = body }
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
