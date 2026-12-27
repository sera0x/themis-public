import SwiftUI
import UIKit

/// The palette the web player already uses: near-black ground, one white
/// accent, a dim grey for secondary text. No second accent colour anywhere.
/// One short confirmation, shown above the tab bar after the sheet
/// that started it has closed (Spotify's "Added to playlist" / "Downloaded").
@MainActor
@Observable
final class ToastCenter {
    static let shared = ToastCenter()
    var message: String?
    var icon: WebIconName?
    private var task: Task<Void, Never>?
    private init() {}
    func show(_ text: String, icon: WebIconName? = nil) {
        task?.cancel()
        message = text
        // An icon makes it read as iOS, not Android: a bare dark pill
        // with text is the Material toast. Infer one when the caller
        // did not pass one.
        if let icon {
            self.icon = icon
        } else if text.hasPrefix("Downloaded") {
            self.icon = .checkmark_circle
        } else if text.hasPrefix("Downloading") {
            self.icon = .download_outline
        } else if text.contains("queue") {
            self.icon = .list
        } else {
            self.icon = .checkmark
        }
        task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { message = nil; self.icon = nil }
        }
    }
}

enum Theme {
    static var glass: Bool { Appearance.shared.mode == .glass }

    static var bg: Color { Color(red: 0x12 / 255, green: 0x12 / 255, blue: 0x12 / 255) }
    static var surface: Color {
        glass ? Color.white.opacity(0.07)
              : Color(red: 0x1A / 255, green: 0x1A / 255, blue: 0x1A / 255)
    }
    static var surfaceHi: Color {
        glass ? Color.white.opacity(0.12)
              : Color(red: 0x24 / 255, green: 0x24 / 255, blue: 0x24 / 255)
    }
    // Bundle 176 token blend (Claude + Kimi, Excel-approved): black C
    // #121212/#1a1a1a/#242424 ground, text #FFF / #AAA / #8A8A8A.
    // `dim` is the lifted secondary (#AAA); `faint` keeps the old
    // #8A8A8A for tertiary text and off-state icons.
    static let accent = Color.white
    static let text = Color.white
    static let dim = Color(red: 0xAA / 255, green: 0xAA / 255, blue: 0xAA / 255)
    static let faint = Color(red: 0x8A / 255, green: 0x8A / 255, blue: 0x8A / 255)

    // Bundle 177 density tokens (measured vs Spotify 414pt, Dec25):
    // 16pt margin (same), 60pt rows with 44pt cover (r4), Library
    // list cover 48 on a 64pt pitch, Library grid 3 col / 12 gutter
    // (~119pt cover vs Spotify 117), chips 32pt tall r8 on #242424
    // with no border (selected white/black), page 22/700, section
    // 20/700, row title 15/500, meta 13/400 #AAA. Icons 24/20/16
    // and 44pt hits unchanged.
    static let margin: CGFloat = 16
    // Bundle 185 (Excel Dec 26, "Copy Spotify closer"): Home shelf
    // density from the clean-cards mock (414pt reference): 18pt
    // margin, 159pt card, 16pt gap, third card peeking ~46pt.
    // Card scales with screen width so the peek survives on a
    // 390pt phone (~150pt card, ~41pt peek) and a 430pt one
    // (~165pt card, ~47pt peek). Shelf grey is the mock's
    // #A7A7A7; `dim` (#AAA) stays for rows elsewhere.
    static let shelfMargin: CGFloat = 18
    static let shelfGap: CGFloat = 16
    static let shelfGrey = Color(red: 0xA7 / 255, green: 0xA7 / 255, blue: 0xA7 / 255)
    static var shelfCardWidth: CGFloat {
        UIScreen.main.bounds.width * 159 / 414
    }
    // Bundle 185 docked bottom (Excel Dec 26: tab bar docked to
    // the bottom edge like Spotify, mini player still floating
    // just above it). Heights are measured ABOVE the bottom safe
    // area: the tab bar's background extends through the safe
    // area to the physical bottom edge (56 + 34 home-indicator
    // inset = 90pt physical on Face ID phones), so labels sit
    // above the home indicator with the inset inside the bar.
    // Stack top above the safe area = 56 + 8 + 56 = 120 (the old
    // floating pill stack was 15 + 56 + 8 + 56 = 135), so every
    // content bottom inset drops exactly 15 and keeps its old
    // clearance over the stack.
    static let dockTabHeight: CGFloat = 56
    static let dockMiniHeight: CGFloat = 56
    static let dockGap: CGFloat = 8
    /// Main-tab scroll inset (was 190): clears mini + tab and,
    /// within 3pt as before, the 50pt download pill above them.
    static let dockContentInset: CGFloat = 175
    /// Pushed-page (artist/playlist/shelf) inset (was 160):
    /// 25pt clearance over the mini player's top, as before.
    static let dockPageInset: CGFloat = 145
    // Bundle 182 scale option (Claude row 64/48/12). CONFLICT:
    // bundle 177 measured Spotify at 60/44 and Excel ordered
    // scale-down Dec 25. Apply only on his verdict.
    static let rowHeight: CGFloat = 64
    static let rowCover: CGFloat = 48
    static let rowCoverRadius: CGFloat = 4
    static let libraryCover: CGFloat = 48
    static let libraryPitch: CGFloat = 64
    static let chipHeight: CGFloat = 32
    static let chipRadius: CGFloat = 8
    /// ON track / selected fill for toggled controls. Never white:
    /// the knob/icon/text on top is white, so a white fill made the
    /// whole control one solid white block (Excel, 2026-12-16).
    /// Mid-dark grey keeps the white knob clearly visible.
    static let toggleOn = Color(red: 0x5C / 255, green: 0x5C / 255, blue: 0x5C / 255)
    static var hairline: Color { Color.white.opacity(glass ? 0.08 : 0.07) }

    /// Web liquid glass: --glass rgba(26,26,26,.62), --glass-line
    /// rgba(255,255,255,.08), backdrop blur(24px) saturate(180%). SwiftUI
    /// has no saturate filter, so the material carries the blur and this
    /// tint carries the colour.
    static var glassTint: Color { Color(red: 0x1A / 255, green: 0x1A / 255, blue: 0x1A / 255).opacity(0.62) }
    static var glassLine: Color { Color.white.opacity(0.08) }

    /// Build 162 de-uniformed radii (AI-look audit): one radius
    /// family for everything read as a template. Art 8, cards 12,
    /// fields 12 (not full pill), sheets 24 top.
    static var radius: CGFloat { 10 }
    static var cardRadius: CGFloat { 10 }
    static let artRadius: CGFloat = 6
    static let fieldRadius: CGFloat = 12
    static let sheetRadius: CGFloat = 24
}

extension Font {
    /// Bundle 176 typeface: Figtree (SIL OFL 1.1, the free Circular
    /// lookalike Excel approved -- no pirated Circular). Only three
    /// weights exist in the design: 400 / 500 / 700. Anything heavier
    /// or lighter a caller asks for is clamped onto those, so no
    /// surface can drift back to semibold/heavy.
    ///
    /// The TTFs are fetched in CI (native/scripts/fetch_figtree.py)
    /// because the push path is text-only; if they are ever missing
    /// from the bundle this falls back to the system font at the
    /// same size/weight instead of crashing or rendering blank.
    static func themis(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        _ = FigtreeEmbedded.registerOnce
        let name: String
        let fallback: Font.Weight
        switch weight {
        case .medium:
            name = "Figtree-Medium"; fallback = .medium
        case .bold, .heavy, .black, .semibold:
            name = "Figtree-Bold"; fallback = .bold
        default:
            name = "Figtree-Regular"; fallback = .regular
        }
        if UIFont(name: name, size: size) != nil {
            return .custom(name, size: size)
        }
        return .system(size: size, weight: fallback)
    }
}

/// Drop the keyboard from anywhere, including non-View code
/// (ActionCenter). Other apps drop the keyboard when you tap anywhere
/// else on the screen; the search field is global, so this has to
/// work from any tab, not just from the view that owns the field.
func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

extension View {

    /// One shared treatment for every control disc/pill (top buttons,
    /// 1x pill, videocam badge) -- the 1.17do glass fix. The old
    /// liquidGlass is a fixed white 0.18 fill under clear glass, so on
    /// light art the disc went near-white with a white glyph on top.
    /// controlGlass puts a translucent dark fill underneath instead,
    /// so the glyph reads on light AND dark art; the clear-glass layer
    /// still applies when Glass is ON, so it reads as glass, not as a
    /// solid disc.
    @ViewBuilder
    func controlGlass<S: Shape>(_ shape: S, glassOpacity: Double = 0.45) -> some View {
        Group {
            if #available(iOS 26.0, *), Theme.glass {
                self
                    .background(shape.fill(Color.black.opacity(glassOpacity)))
                    .glassEffect(.clear, in: shape)
            } else if Theme.glass {
                // Older iOS glass: translucent dark fill, no
                // material -- these discs come in rows (player
                // extraRow) and stacked blurs are the perf cap.
                // The 0.25 stroke below carries the glass edge.
                self
                    .background(shape.fill(Color.black.opacity(glassOpacity)))
            } else {
                // Classic is flat, discs included (bundle 185
                // glass audit): solid #242424, white glyph on
                // top reads on light and dark art alike.
                self
                    .background(shape.fill(Color(red: 0x24 / 255, green: 0x24 / 255, blue: 0x24 / 255)))
            }
        }
        .overlay(shape.stroke(Color.white.opacity(0.25), lineWidth: 1))
    }

    /// Light frosted fill, now only the in-flow login card
    /// (bundle 185 glass audit moved every floating surface to
    /// barGlass/controlGlass: this white 0.18 body has no blur
    /// on older iOS and washes white text out over light
    /// content). In-flow over the screen wash there is nothing
    /// behind the card to blur, so the fill + clear glass on
    /// iOS 26 / hairline on older iOS is the whole treatment;
    /// Classic is the flat surface.
    @ViewBuilder
    func liquidGlass<S: Shape>(_ shape: S) -> some View {
        Group {
            if #available(iOS 26.0, *), Theme.glass {
                // Clear native Liquid Glass with a white body underneath:
                // 1.17dd's 0.08 fill still read as too glossy and too
                // see-through. The 0.18 fill gives the glass real
                // substance -- frosted, not shiny -- without blur
                // (.regular / .ultraThinMaterial stay out; the user
                // still wants clear glass, just not a bare window).
                self
                    .background(shape.fill(Color.white.opacity(0.18)))
                    .glassEffect(.clear, in: shape)
            } else if Theme.glass {
                // No glassEffect here (older iOS): no material at all,
                // just a white fill and the hairline, so the surface
                // reads frosted instead of see-through.
                self
                    .background(shape.fill(Color.white.opacity(0.18)))
                    .overlay(shape.stroke(Theme.glassLine, lineWidth: 1))
            } else {
                self
                    .background(shape.fill(Theme.surface))
                    .overlay(shape.stroke(Theme.hairline, lineWidth: 1))
            }
        }
        // Prism Warp is only a near-invisible top wash on the lens
        // now: the white edge stroke is gone (1.17dd, the user could
        // still see the white line). No painted overlay on top -- an
        // overlay both fakes the effect and eats touches (it covered
        // the tab bar, so Home/Discover/Search/Library/You stopped
        // tapping). The glass is clear; the system does the prism.
    }

    /// Floating chrome that sits over scrolling content: the tab
    /// bar, mini player, toast/download/offline pills, and (via
    /// fieldGlass) the search field. It follows Appearance
    /// (bundle 185, Excel Dec 26 on build 184: "Search bar isnt
    /// glass?" -- the field shared bundle 182's solid-everywhere
    /// bottom-bar fill, so Glass and Classic looked identical).
    ///
    /// Glass is dimmed glass, never a bare window: bundle 182's
    /// readability verdict stands, list text must not read
    /// through. iOS 26: the dark tint at `glassOpacity` under
    /// clear glassEffect (edge refraction/prism, tint carries
    /// contrast). Older iOS: one ultraThinMaterial (the blur)
    /// under the same tint -- one material per surface, never
    /// stacked. Classic: flat solid (`classicFill`, default the
    /// tint itself) with the hairline, no blur, no refraction.
    /// The top/bottom scrims behind the bars dim what is behind
    /// them further, so these opacities are the floor, not the
    /// whole contrast story.
    @ViewBuilder
    func barGlass<S: Shape>(_ shape: S,
                            tint: Color = Color(red: 0x1A / 255, green: 0x1A / 255, blue: 0x1A / 255),
                            glassOpacity: Double = 0.78,
                            classicFill: Color? = nil) -> some View {
        Group {
            if #available(iOS 26.0, *), Theme.glass {
                self
                    .background(shape.fill(tint.opacity(glassOpacity)))
                    .glassEffect(.clear, in: shape)
            } else if Theme.glass {
                self
                    .background(shape.fill(tint.opacity(glassOpacity)))
                    .background(shape.fill(Material.ultraThinMaterial))
            } else {
                self
                    .background(shape.fill(classicFill ?? tint))
            }
        }
        .overlay(shape.stroke(Theme.hairline, lineWidth: 1))
    }

    /// The search field: lighter than the bottom bars (the web
    /// --glass token, #1a1a1a at 0.62) because TopScrim already
    /// dims the content behind it and the typed text is white;
    /// Classic is flat #242424 so the field still stands off
    /// the #121212 ground.
    func fieldGlass<S: Shape>(_ shape: S) -> some View {
        barGlass(shape,
                 glassOpacity: 0.62,
                 classicFill: Color(red: 0x24 / 255, green: 0x24 / 255, blue: 0x24 / 255))
    }

    /// scrollEdgeEffectHidden is iOS 26-only and the deployment target
    /// is 17.0, so calling it directly fails the archive on the GitHub
    /// runner (build 67, run 49127334603). Apply it where it exists;
    /// older iOS keeps the default scroll edge effect.
    @ViewBuilder
    func hideTopScrollEdge() -> some View {
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectHidden(true, for: .top)
        } else {
            self
        }
    }

    func screenBackground() -> some View {
        background(
            ZStack {
                Theme.bg
                if Theme.glass {
                    // A soft top wash is what makes the translucent panels
                    // read as glass instead of flat grey. Kept faint
                    // (0.04): the wash itself is part of the gloss the
                    // user is pushing back on.
                    RadialGradient(colors: [Color.white.opacity(0.04), .clear],
                                   center: .top, startRadius: 10, endRadius: 620)
                }
            }
            .ignoresSafeArea()
        )
    }
}

/// Row of a horizontally scrolling shelf.
struct TrackCard: View {
    let track: Track
    var width: CGFloat = 148
    var onPlay: () -> Void

    var body: some View {
        Button(action: onPlay) {
            VStack(alignment: .leading, spacing: 8) {
                // 148pt card: 320px cover is retina-sharp and a
                // fifth the bytes of 640 (20KB vs 96KB measured),
                // so shelves fill in instead of queueing behind
                // oversized downloads. Player still gets 1280.
                Artwork(url: track.artURL(size: 320), fallbacks: track.artFallbacks, placeholderInitial: track.displayTitle, placeholderSize: 44)
                    .frame(width: width, height: width)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius, style: .continuous))
                // Bundle 185 label stack below clean art (no pill
                // or rank drawn on the cover): type 13 grey ->
                // title 16/700 white -> artist 13.5 grey, each
                // up to 2 lines. Same Single/Song rule as
                // TrackRow: a release named after the song is a
                // Single.
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.album?.lowercased() == track.title.lowercased()
                         && !(track.album?.isEmpty ?? true) ? "Single" : "Song")
                        .font(.themis(13))
                        .foregroundStyle(Theme.shelfGrey)
                        .lineLimit(1)
                    Text(track.title)
                        .font(.themis(16, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(2)
                    Text(track.artist)
                        .font(.themis(13.5))
                        .foregroundStyle(Theme.shelfGrey)
                        .lineLimit(2)
                }
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainHit())
        .trackMenu(track)
    }
}

/// Track row used in queues, search results and playlists. Tapping plays; the
/// trailing ellipsis and a long press both open the same actions the web
/// player offers, so a song never has to be opened full-screen to be queued,
/// liked or downloaded.
/// The long-press song menu, shared by every track row and card in
/// the app (1.17dr). TrackRow had the only copy; Downloads,
/// SmartPlaylist, PlaylistRow, ArtistRow, TrackCard, the
/// recently-played cards, Profile history / top tracks and the
/// queue all had none, so a track could only be queued, liked or
/// downloaded from some screens. One menu everywhere: a native
/// context menu, not a custom onLongPressGesture -- the system
/// handles it, so it fires reliably even in a ScrollView and feels
/// like every other app.
struct TrackMenuModifier: ViewModifier {
    let track: Track
    @State private var downloads = DownloadStore.shared
    @State private var library = LibraryState.shared
    @State private var connectivity = Connectivity.shared
    @StateObject private var share = ShareCenter.shared

    func body(content: Content) -> some View {
        content.contextMenu {
            // Bundle 186: share first.
            Button {
                share.shareArtwork(track: track)
            } label: { Label("Share artwork", systemImage: "photo") }
            Button {
                share.shareLyrics(track: track)
            } label: { Label("Share lyrics", systemImage: "doc.text") }
            Button {
                Player.shared.playNext(track)
                ToastCenter.shared.show("Playing next.")
            } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") }
            Button {
                Player.shared.addToQueue(track)
                ToastCenter.shared.show("Added to queue.")
            } label: { Label("Add to queue", systemImage: "plus") }
            Button {
                Task { await library.toggleLike(track) }
            } label: {
                Label(library.isLiked(track) ? "Remove from Liked Songs" : "Like",
                      systemImage: library.isLiked(track) ? "heart.fill" : "heart")
            }
            Button {
                downloads.download(track)
                ToastCenter.shared.show("Downloading…")
            } label: { Label(downloads.menuLabel(for: track), systemImage: "arrow.down") }
                .disabled(connectivity.isOffline)
            Button {
                ActionCenter.shared.openArtist(track.artist)
            } label: { Label("Go to artist", systemImage: "person") }
            Button {
                // Copy link is a THEMIS link, never the YouTube source:
                // /s/track lands on the song (Open in THEMIS / Play on
                // web) whether or not the friend has the app.
                if let link = ShareLinks.track(track) {
                    UIPasteboard.general.string = link.absoluteString
                    ToastCenter.shared.show("Link copied.")
                }
            } label: { Label("Copy link", systemImage: "link") }
            Button {
                ActionCenter.shared.present(track)
            } label: { Label("More…", systemImage: "ellipsis") }
        }
    }
}

extension View {
    /// Long-press a track anywhere to open its menu (the same menu
    /// TrackRow has always shown).
    func trackMenu(_ track: Track) -> some View {
        modifier(TrackMenuModifier(track: track))
    }
}

struct TrackRow: View {
    let track: Track
    var playing: Bool = false
    /// Search rows show only the heart and the '...' -- no duration.
    var showDuration: Bool = true
    var onPlay: () -> Void
    @State private var downloads = DownloadStore.shared
    @State private var library = LibraryState.shared
    @State private var connectivity = Connectivity.shared
    @StateObject private var share = ShareCenter.shared
    /// How far the row has been dragged right (swipe to queue). The row
    /// slides with the finger and a Queue pill fades in, so the swipe
    /// feels like it does something instead of firing silently.
    @State private var dragX: CGFloat = 0
    /// Set the moment a rightward swipe is recognised, before the
    /// finger lifts: the row slides with the finger, so at lift the
    /// touch is still inside the play Button and the Button fires --
    /// the swiped song started playing instead of queueing. The
    /// Button action consumes this flag and does nothing.
    @State private var swipeQueued = false
    @State private var swipeLockedOut = false

    /// The mod labels a row "Single" when the release is named after the
    /// song itself, and "Song" otherwise.
    private var kindLabel: String {
        if let album = track.album, !album.isEmpty,
           album.lowercased() == track.title.lowercased() {
            return "Single"
        }
        return "Song"
    }

    /// Width the trailing heart / duration / '...' overlay occupies,
    /// reserved inside the play button so the title truncates before
    /// it instead of running underneath.
    private var trailingReserve: CGFloat {
        (playing || showDuration) ? 150 : 106
    }

    var body: some View {
        // Build 103: the play Button spans the FULL row width. It used
        // to cover only art+title (the left side), with Spacer + heart
        // + '...' outside it under the row's contentShape/contextMenu/
        // swipe-drag -- and a vertical scroll starting on that right
        // side never reached the ScrollView ("search only scrolls on
        // the left"). Now the whole row surface is the same Button
        // that always scrolled fine on the left; the trailing
        // controls ride in an overlay and still win their own taps.
        Button {
            // A swipe-to-queue must never fall through to play:
            // the row slides with the finger, so at lift the touch
            // is still inside this Button. The gesture sets
            // swipeQueued mid-drag; consume it here and stay put.
            if swipeQueued {
                swipeQueued = false
                return
            }
            onPlay()
        } label: {
            HStack(spacing: 12) {
                Artwork(url: track.artURL(size: 240), fallbacks: track.artFallbacks, placeholderInitial: track.displayTitle)
                    .frame(width: Theme.rowCover, height: Theme.rowCover)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.rowCoverRadius, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        if downloads.isDownloaded(track.videoId) {
                            WebIcon(name: .download_outline, size: 12)
                                .foregroundStyle(Theme.text)
                                .background(Circle().fill(Theme.bg).padding(-1))
                                .offset(x: 3, y: 3)
                        }
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.themis(16, weight: .medium))
                        .foregroundStyle(playing ? Theme.accent : Theme.text)
                        .lineLimit(1)
                    Text("\(kindLabel) • \(track.artist)")
                        .font(.themis(14))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
            }
            .padding(.vertical, 4)
            .padding(.trailing, trailingReserve)
            .frame(maxWidth: .infinity, minHeight: Theme.rowHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainHit())
        .overlay(alignment: .trailing) {
            // Trailing controls on one line: heart, duration, more.
            HStack(spacing: 10) {
                Button {
                    Task { await library.toggleLike(track) }
                } label: {
                    Image(systemName: library.isLiked(track) ? "heart.fill" : "heart")
                        .font(.system(size: 20))
                        .foregroundStyle(library.isLiked(track) ? Color.white : Color.white.opacity(0.55))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
                .accessibilityLabel(library.isLiked(track) ? "In Liked Songs" : "Add to Liked Songs")

                if playing {
                    EqBars(color: Theme.accent)
                        .frame(width: 34, alignment: .center)
                        .allowsHitTesting(false)
                } else if showDuration {
                    Text(track.durationMs.flatMap { $0 > 2000 ? Self.clock(Double($0) / 1000) : nil } ?? "")
                        .font(.themis(12).monospacedDigit())
                        .foregroundStyle(Theme.faint)
                        .frame(minWidth: 34, alignment: .trailing)
                        .allowsHitTesting(false)
                }

                Button {
                    ActionCenter.shared.present(track)
                } label: {
                    WebIcon(name: .ellipsis_horizontal, size: 20)
                        .foregroundStyle(Theme.dim)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .accessibilityLabel("More options")
            }
        }
        // The whole row -- art, name, the empty middle, the heart and
        // the '...' -- answers a press-and-hold. Without a content
        // shape the Spacer and the gaps between the trailing buttons
        // were not hittable, so the menu only opened on the art-to-name
        // stretch and nowhere else on the line.
        .contentShape(Rectangle())
        // Long-press the row for the song menu -- the shared
        // .trackMenu (same menu on every track row/card in the app).
        .trackMenu(track)
        // Swipe right to add to queue. swipeActions only fires inside
        // a List, and every screen here is a ScrollView, so the swipe
        // has to be a gesture: simultaneous with the ScrollView so
        // vertical scrolling is untouched. The row slides with the
        // finger and a Queue pill fades in; past 56pt (or a flick) it queues and
        // snaps back.
        .offset(x: dragX)
        .overlay(alignment: .leading) {
            if dragX > 12 {
                HStack(spacing: 5) {
                    Image(systemName: "text.line.first.and.arrowtriangle.forward")
                    Text("Queue")
                }
                .font(.themis(12, weight: .bold))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Theme.surfaceHi, in: Capsule())
                .opacity(min(1, dragX / 60))
                .offset(x: -dragX + 8)
            }
        }
        .accessibilityIdentifier("track-row-\(track.id)")
        .accessibilityAction(named: "Add to queue") {
            Player.shared.addToQueue(track)
            ToastCenter.shared.show("Added to queue.")
        }
        .simultaneousGesture(
            // 24pt, not 12: at 12 the row gesture recognised inside
            // the ScrollView's own pan threshold and competed with
            // every scroll start (build 140). Queue threshold is
            // 56pt, so a deliberate swipe still queues easily.
            DragGesture(minimumDistance: 24)
                .onChanged { value in
                    let w = value.translation.width, h = value.translation.height
                    // Direction lock (build 124): a mostly-vertical drag is a
                    // scroll -- lock swipe out for this gesture so search
                    // scrolls freely; only a clearly horizontal drag queues.
                    // Write state ONCE (build 140): this used to set
                    // swipeLockedOut/dragX on every move event of a
                    // scroll, re-rendering the touched row under the
                    // finger for the whole drag.
                    if !swipeLockedOut, abs(h) > 14, abs(h) > abs(w) {
                        swipeLockedOut = true
                        if dragX != 0 { dragX = 0 }
                    }
                    if !swipeLockedOut, w > 24, abs(h) < w * 0.35 {
                        dragX = min(110, w)
                        if !swipeQueued { swipeQueued = true }
                    } else if dragX != 0 {
                        // The drag turned vertical (a scroll): un-slide
                        // at once instead of leaving the row offset
                        // under the scrolling list until lift.
                        dragX = 0
                    }
                }
                .onEnded { value in
                    let w = value.translation.width, h = value.translation.height
                    if !swipeLockedOut, abs(h) < abs(w) * 0.35 + 12,
                       w > 56 || value.predictedEndTranslation.width > 120 {
                        Player.shared.addToQueue(track)
                        ToastCenter.shared.show("Added to queue.")
                    }
                    swipeLockedOut = false
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { dragX = 0 }
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        swipeQueued = false
                    }
                }
        )
    }

    // MARK: - Genre art

    /// A genre tile's cover that rotates through the genre's art every few
    /// seconds, so the browse grid does not show one image forever.
    struct GenreTileArt: View {
        let item: GenreBrowseItem
        @State private var idx = 0

        private var urls: [String] {
            item.covers.isEmpty ? [item.cover].compactMap { $0 } : item.covers
        }

        var body: some View {
            ZStack {
                if let url = urls.isEmpty ? nil : urls[idx % urls.count],
                   let u = URL(string: url) {
                    AsyncImage(url: u) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            RoundedRectangle(cornerRadius: 8).fill(Theme.surfaceHi)
                        }
                    }
                    .id(idx)
                    .transition(.opacity)
                } else {
                    RoundedRectangle(cornerRadius: 8).fill(Theme.surfaceHi)
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .task {
                guard urls.count > 1 else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                    withAnimation(.easeInOut(duration: 0.6)) { idx += 1 }
                }
            }
        }
    }

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Playlist-length total, approximate: "18h 43m", never the
    /// track clock's unbounded minutes ("1123:40", Excel Dec 26).
    static func approxDuration(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
        if m > 0 { return "\(m)m" }
        return clock(Double(seconds))
    }
}

/// Readable B/W toggle (build 162, AI-look audit): white track +
/// black knob when on, dark track + white knob when off. The
/// native Toggle cannot do this -- tint colours the track only
/// and the knob stays white, so a white track was one solid
/// white block (Excel, 2026-12-16). Same 51x31 size as the
/// system switch; accessibilityRepresentation keeps the real
/// switch trait/value for VoiceOver and UI tests.
struct BWToggleStyle: ToggleStyle {
    private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            Spacer(minLength: 8)
            Capsule()
                .fill(configuration.isOn ? Color.white : Color.white.opacity(0.16))
                .frame(width: 51, height: 31)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle()
                        .fill(configuration.isOn ? Color.black : Color.white)
                        .frame(width: 27, height: 27)
                        .padding(2)
                }
                .contentShape(Capsule())
                .onTapGesture {
                    if reduceMotion {
                        configuration.isOn.toggle()
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            configuration.isOn.toggle()
                        }
                    }
                }
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}
