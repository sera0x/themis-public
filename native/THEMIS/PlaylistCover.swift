import SwiftUI

/// Generated playlist covers (build 105): every playlist / smart list /
/// mood gets one of five cover styles -- diagonal, hero-blur, film-strip,
/// waveform, mosaic (never stacked) -- picked deterministically from a
/// hash of its id, so the same playlist keeps its style on every screen
/// and every launch while neighbours in the grid differ. The stock colour
/// pair and the pattern (waves / stripes / dots / halftone / grid /
/// checker) come from the same hash. Track art is woven into the style
/// where the caller has it (playlist page: up to four tracks; library
/// tile: the one cover the summary carries); with no art the style is
/// drawn from the colour pair + pattern alone, so an empty playlist
/// still has a real cover. An uploaded cover always wins and is shown
/// plain, exactly as the listener chose it.

enum CoverStyleKind: Int, CaseIterable {
    case diagonal, heroBlur, filmStrip, waveform, mosaic
}

enum CoverPattern: Int, CaseIterable {
    case waves, stripes, dots, halftone, grid, checker
}

/// The deterministic look of one seed: style + colour pair + pattern.
struct CoverLook {
    let kind: CoverStyleKind
    let pattern: CoverPattern
    let pair: (Color, Color)
    let hash: UInt64

    /// Stock pairs, led by the six from the diagonal-covers mockup.
    static let stockPairs: [(Color, Color)] = [
        (Color(red: 0.96, green: 0.78, blue: 0.51), Color(red: 0.71, green: 0.36, blue: 0.24)), // sand / rust
        (Color(red: 0.25, green: 0.92, blue: 0.71), Color(red: 0.10, green: 0.32, blue: 0.40)), // mint / teal
        (Color(red: 0.36, green: 0.39, blue: 1.00), Color(red: 0.05, green: 0.06, blue: 0.20)), // indigo / navy
        (Color(red: 1.00, green: 0.42, blue: 0.62), Color(red: 0.36, green: 0.08, blue: 0.22)), // pink / plum
        (Color(red: 1.00, green: 0.82, blue: 0.20), Color(red: 0.80, green: 0.25, blue: 0.10)), // yellow / ember
        (Color(red: 0.30, green: 0.90, blue: 0.42), Color(red: 0.94, green: 0.55, blue: 0.12)), // green / orange
        (Color(red: 0.72, green: 0.55, blue: 0.98), Color(red: 0.24, green: 0.12, blue: 0.42)), // violet / blackberry
        (Color(red: 0.45, green: 0.78, blue: 0.98), Color(red: 0.08, green: 0.24, blue: 0.52)), // sky / deep blue
        (Color(red: 0.94, green: 0.90, blue: 0.78), Color(red: 0.42, green: 0.48, blue: 0.24)), // cream / olive
        (Color(red: 0.98, green: 0.55, blue: 0.45), Color(red: 0.45, green: 0.12, blue: 0.18)), // coral / burgundy
    ]

    /// FNV-1a, the same stable hash ImageStore keys its cache with.
    /// Swift's Hasher is seeded per launch, so it can never be used
    /// here: the style would change every time the app opens.
    static func fnv(_ seed: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    init(seed: String,
         kind: CoverStyleKind? = nil,
         pattern: CoverPattern? = nil,
         pairIndex: Int? = nil,
         presetPair: (Color, Color)? = nil) {
        let hash = Self.fnv(seed.isEmpty ? "themis" : seed)
        self.hash = hash
        self.kind = kind ?? CoverStyleKind(rawValue: Int(hash % 5)) ?? .diagonal
        self.pattern = pattern ?? CoverPattern(rawValue: Int((hash >> 16) % 6)) ?? .waves
        if let presetPair {
            self.pair = presetPair
        } else {
            let index = pairIndex ?? Int((hash >> 8) % UInt64(Self.stockPairs.count))
            self.pair = Self.stockPairs[abs(index) % Self.stockPairs.count]
        }
    }

    /// Deterministic 0...1 value per index (waveform bar heights).
    func unit(_ index: Int) -> Double {
        var h = hash ^ (UInt64(index + 1) &* 0x9e3779b97f4a7c15)
        h ^= h >> 33
        h = h &* 0xff51afd7ed558ccd
        h ^= h >> 33
        return Double(h % 1000) / 1000.0
    }
}

/// One generated cover. Callers give it an explicit square frame; it
/// fills that frame and clips itself to `cornerRadius`.
struct PlaylistCoverView: View {
    /// Playlist id (name only when there is no id), smart key, mood key.
    let seed: String
    /// Track art, best first. Empty is fine: the cover is drawn from
    /// the stock pair + pattern.
    var artURLs: [URL?] = []
    /// The listener's own uploaded cover: shown plain, never restyled.
    var uploadedURL: URL? = nil
    /// A built-in preset the listener picked: its two colours become
    /// the pair, so their choice survives inside the generated style.
    var preset: String? = nil
    /// Curated overrides (the six moods); nil means "from the hash".
    var kind: CoverStyleKind? = nil
    var pattern: CoverPattern? = nil
    var pairIndex: Int? = nil
    var cornerRadius: CGFloat = Theme.radius
    /// Bundle191: title drawn on the gradient cover (smart /
    /// mood), never over real/uploaded art.
    var coverTitle: String? = nil
    var coverSub: String? = nil

    private var look: CoverLook {
        var presetPair: (Color, Color)? = nil
        if let preset, let builtIn = CoverPreset(rawValue: preset),
           builtIn.colors.count >= 2 {
            presetPair = (builtIn.colors[0], builtIn.colors[1])
        }
        return CoverLook(seed: seed, kind: kind, pattern: pattern,
                         pairIndex: pairIndex, presetPair: presetPair)
    }

    private var arts: [URL] { artURLs.compactMap { $0 } }

    var body: some View {
        GeometryReader { geo in
            content(size: geo.size)
                .frame(width: geo.size.width, height: geo.size.height)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }

    /// Map a smart/mood seed to its fixed A palette; anything
    /// else (user playlist id) seeds its own bloom.
    static func gradientKey(seed: String) -> String {
        let s = seed.lowercased()
        if s.contains("blend") { return "blend" }
        if s.contains("circle") { return "circle" }
        if s.contains("liked") || s.contains("heart") { return "liked" }
        if s.contains("rediscover") { return "rediscover" }
        if s.contains("repeat") { return "repeat" }
        if s.contains("daily") || s.contains("made") || s.contains("discover")
            || s.contains("mix") { return "daily" }
        return seed
    }

    @ViewBuilder
    private func content(size: CGSize) -> some View {
        // Build 119 (Excel's rule): a generated pattern is ONLY for a
        // playlist with no image set. An uploaded cover, or any real
        // track art, shows plain and full-bleed -- never clipped to a
        // triangle, blurred behind an inset, cut into strips, or
        // quartered with patterned tiles. A preset is a choice for a
        // cover with no image; it must not restyle real art either.
        // The five generated styles below now draw only when there
        // is no image at all (empty playlist, artless tracks, a mood
        // before its art is fetched).
        if let uploadedURL {
            Artwork(url: uploadedURL)
                .frame(width: size.width, height: size.height)
        } else if let art = arts.first {
            Artwork(url: art)
                .frame(width: size.width, height: size.height)
        } else {
            // Bundle190: A Mesh Bloom everywhere (Excel pick).
            // Manually-made/generated covers are the mesh-bloom
            // gradient, clean (label sits below in rows); the old
            // diagonal/pattern styles no longer draw. Real art and
            // uploaded covers above still show plain. A picked
            // preset keeps its two colours as the bloom palette.
            GradientCover(key: Self.gradientKey(seed: seed),
                          title: coverTitle, sub: coverSub,
                          palette: preset == nil ? nil
                              : [look.pair.1, look.pair.1, look.pair.0, look.pair.0])
                .frame(width: size.width, height: size.height)
        }
    }

    // MARK: - Styles

    /// Diagonal split: track art (or the light colour) top-left, the
    /// dark colour bottom-right, pattern over the colour half.
    private func diagonal(_ size: CGSize) -> some View {
        ZStack {
            look.pair.1
            if let art = arts.first {
                Artwork(url: art)
                    .frame(width: size.width, height: size.height)
                    .clipShape(TriangleShape(corner: .topLeading))
            } else {
                look.pair.0
                    .clipShape(TriangleShape(corner: .topLeading))
            }
            CoverPatternView(pattern: look.pattern)
                .frame(width: size.width, height: size.height)
                .clipShape(TriangleShape(corner: .bottomTrailing))
            if arts.isEmpty {
                CoverPatternView(pattern: look.pattern, alpha: 0.20)
                    .frame(width: size.width, height: size.height)
                    .clipShape(TriangleShape(corner: .topLeading))
            }
        }
    }

    /// The cover blurred full-bleed with the sharp art inset on top.
    private func heroBlur(_ size: CGSize) -> some View {
        ZStack {
            if let art = arts.first {
                Artwork(url: art)
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(1.25)
                    .blur(radius: 18)
                Color.black.opacity(0.22)
                Artwork(url: art)
                    .frame(width: size.width * 0.62, height: size.height * 0.62)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: .black.opacity(0.45), radius: 14, y: 8)
            } else {
                LinearGradient(colors: [look.pair.0, look.pair.1],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                CoverPatternView(pattern: look.pattern, alpha: 0.18)
                    .frame(width: size.width, height: size.height)
                    .blur(radius: 3)
                ZStack {
                    look.pair.0
                    CoverPatternView(pattern: look.pattern)
                }
                .frame(width: size.width * 0.62, height: size.height * 0.62)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: .black.opacity(0.45), radius: 14, y: 8)
            }
        }
    }

    /// Three vertical strips with sprocket holes down both edges.
    /// Three track arts when there are three; with one, the art takes
    /// the centre strip and patterned colour flanks it.
    private func filmStrip(_ size: CGSize) -> some View {
        let strip = size.width / 3
        return ZStack {
            HStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { index in
                    filmCell(index: index, width: strip, height: size.height)
                }
            }
            HStack {
                sprockets(height: size.height)
                Spacer()
                sprockets(height: size.height)
            }
            .padding(.horizontal, 5)
        }
    }

    @ViewBuilder
    private func filmCell(index: Int, width: CGFloat, height: CGFloat) -> some View {
        if arts.count >= 3 {
            Artwork(url: arts[index])
                .frame(width: width, height: height)
                .clipped()
        } else if arts.count == 2, index != 1 {
            Artwork(url: arts[index == 0 ? 0 : 1])
                .frame(width: width, height: height)
                .clipped()
        } else if arts.count == 1, index == 1 {
            Artwork(url: arts[0])
                .frame(width: width, height: height)
                .clipped()
        } else {
            ZStack {
                index == 1 ? look.pair.0 : look.pair.1
                CoverPatternView(pattern: look.pattern)
            }
            .frame(width: width, height: height)
            .clipped()
        }
    }

    private func sprockets(height: CGFloat) -> some View {
        let count = max(4, Int(height / 22))
        return VStack(spacing: height / CGFloat(count) - 5) {
            ForEach(0..<count, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.white.opacity(0.55))
                    .frame(width: 5, height: 5)
            }
        }
    }

    /// Darkened art (or the dark colour) behind deterministic bars.
    private func waveform(_ size: CGSize) -> some View {
        let bars = 24
        let barWidth = max(2, size.width * 0.018)
        return ZStack {
            if let art = arts.first {
                Artwork(url: art)
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(1.2)
                    .blur(radius: 14)
                Color.black.opacity(0.45)
            } else {
                LinearGradient(colors: [look.pair.1, look.pair.1.opacity(0.75)],
                               startPoint: .top, endPoint: .bottom)
                CoverPatternView(pattern: look.pattern, alpha: 0.14)
                    .frame(width: size.width, height: size.height)
            }
            HStack(alignment: .center, spacing: size.width * 0.016) {
                ForEach(0..<bars, id: \.self) { index in
                    Capsule()
                        .fill(arts.isEmpty ? look.pair.0 : Color.white.opacity(0.92))
                        .frame(width: barWidth,
                               height: size.height * (0.18 + 0.58 * look.unit(index)))
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }

    /// Full-bleed 2x2, no gaps (the mood-row mockup's Slow Morning
    /// fix). Missing tiles are patterned colour, never empty boxes.
    private func mosaic(_ size: CGSize) -> some View {
        let tile = CGSize(width: size.width / 2, height: size.height / 2)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                mosaicCell(index: 0, size: tile)
                mosaicCell(index: 1, size: tile)
            }
            HStack(spacing: 0) {
                mosaicCell(index: 2, size: tile)
                mosaicCell(index: 3, size: tile)
            }
        }
    }

    @ViewBuilder
    private func mosaicCell(index: Int, size: CGSize) -> some View {
        if index < arts.count {
            Artwork(url: arts[index])
                .frame(width: size.width, height: size.height)
                .clipped()
        } else {
            ZStack {
                index % 2 == 0 ? look.pair.0 : look.pair.1
                CoverPatternView(pattern: look.pattern)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
    }

    /// Is this server cover string the listener's own upload (shown
    /// plain) rather than track art to weave into a style? Uploads
    /// come back as a cover file path; track art is an /artwork URL
    /// or an external thumbnail CDN. If the server ever renames its
    /// upload path this is the one place to teach.
    static func uploadedCoverURL(_ cover: String?) -> URL? {
        guard let cover, !cover.isEmpty else { return nil }
        let lower = cover.lowercased()
        guard lower.contains("cover"), !lower.contains("/artwork") else { return nil }
        return API.mediaURL(cover)
    }
}

/// Half of the square, split on the top-right to bottom-left diagonal.
struct TriangleShape: Shape {
    enum Corner { case topLeading, bottomTrailing }
    let corner: Corner

    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch corner {
        case .topLeading:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        case .bottomTrailing:
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
        path.closeSubpath()
        return path
    }
}

/// One stock pattern in white over a colour half / tile.
struct CoverPatternView: View {
    let pattern: CoverPattern
    var alpha: Double = 0.28

    var body: some View {
        Canvas { context, size in
            guard size.width > 4, size.height > 4 else { return }
            let ink = Color.white.opacity(alpha)
            switch pattern {
            case .waves:
                let rows = 6
                for row in 0..<rows {
                    let baseY = size.height * (CGFloat(row) + 0.5) / CGFloat(rows)
                    var path = Path()
                    let steps = 24
                    for step in 0...steps {
                        let x = size.width * CGFloat(step) / CGFloat(steps)
                        let phase = Double(step) / Double(steps) * Double.pi * 2
                            + Double(row) * 0.7
                        let y = baseY + CGFloat(sin(phase)) * size.height * 0.022
                        if step == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    context.stroke(path, with: .color(ink),
                                   lineWidth: max(1.5, size.width * 0.012))
                }
            case .stripes:
                let spacing = size.width / 9
                var x = -size.height
                while x < size.width + spacing {
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: size.height))
                    path.addLine(to: CGPoint(x: x + size.height * 0.7, y: 0))
                    context.stroke(path, with: .color(ink), lineWidth: spacing * 0.42)
                    x += spacing
                }
            case .dots, .halftone:
                let spacing = size.width / 7
                let cols = Int(size.width / spacing) + 1
                let rows = Int(size.height / spacing) + 1
                for col in 0..<cols {
                    for row in 0..<rows {
                        let cx = (CGFloat(col) + 0.5) * spacing
                        let cy = (CGFloat(row) + 0.5) * spacing
                        let radius: CGFloat
                        if pattern == .dots {
                            radius = spacing * 0.17
                        } else {
                            let grow = (cx + cy) / max(1, size.width + size.height)
                            radius = 1 + grow * spacing * 0.42
                        }
                        let rect = CGRect(x: cx - radius, y: cy - radius,
                                          width: radius * 2, height: radius * 2)
                        context.fill(Path(ellipseIn: rect), with: .color(ink))
                    }
                }
            case .grid:
                let spacing = size.width / 7
                var x: CGFloat = spacing
                while x < size.width {
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    context.stroke(path, with: .color(ink),
                                   lineWidth: max(1.2, size.width * 0.01))
                    x += spacing
                }
                var y: CGFloat = spacing
                while y < size.height {
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(path, with: .color(ink),
                                   lineWidth: max(1.2, size.width * 0.01))
                    y += spacing
                }
            case .checker:
                let cell = size.width / 6
                let cols = Int(size.width / cell) + 1
                let rows = Int(size.height / cell) + 1
                for col in 0..<cols {
                    for row in 0..<rows where (col + row) % 2 == 0 {
                        let rect = CGRect(x: CGFloat(col) * cell,
                                          y: CGFloat(row) * cell,
                                          width: cell, height: cell)
                        context.fill(Path(rect), with: .color(Color.white.opacity(alpha + 0.10)))
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// The white play disc that overlaps a cover's bottom-right corner
/// (playlist / smart / mood cards, playlist header). Black glyph on
/// white, per the mockups; the chrome around it stays B/W.
struct CoverPlayButton: View {
    var diameter: CGFloat = 32
    var busy: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(Color.white)
                if busy {
                    ProgressView()
                        .tint(.black)
                        .scaleEffect(0.8)
                } else {
                    WebIcon(name: .play, size: diameter * 0.42)
                        .foregroundStyle(Color.black)
                        .offset(x: 1)
                }
            }
            .frame(width: diameter, height: diameter)
            .shadow(color: .black.opacity(0.4), radius: 8, y: 4)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainHit())
        .disabled(busy)
        .accessibilityLabel("Play")
    }
}
