import SwiftUI

/// Bundle190: A Mesh Bloom gradient covers everywhere (Excel pick Dec 27).
/// Replaces manually-made tiles (Blend/Circle/Liked/Rediscover/smart
/// playlists/empty-playlist fallback). AE recipe in SwiftUI: 5 colour
/// points (4-Color Gradient) + heavy blur (Turbulent Displace feel) +
/// screen bloom + baked grain dots (anti-banding). No slope gradient,
/// no border, no pill. Deterministic: seed from cover key / playlist id,
/// palette fixed per key or sampled from top-track cover colours.
/// Server assets (1280/640/320 JPEG) in covers-final/ are the same recipe;
/// this view is the offline/fallback renderer and user-playlist path.
struct GradientCover: View {
    var key: String                 // "blend" | "circle" | "liked" | ...
    var title: String? = nil        // nil = clean art, label below in rows
    var sub: String? = nil
    var palette: [Color]? = nil     // user playlist: [dark, mid, vivid, light]

    static let palettes: [String: [Color]] = [
        "blend":      [rgb(8,20,28),   rgb(0,90,80),   rgb(0,200,160), rgb(190,255,190)], // build218: green restored (Excel: ash not it, Blend green all round)
        "circle":     [rgb(16,8,40),   rgb(70,20,140), rgb(200,60,220),rgb(255,200,240)], // build218: colour restored, ash removed
        "liked":      [rgb(30,4,20),   rgb(140,10,60), rgb(255,60,110),rgb(255,210,220)],
        "rediscover": [rgb(24,14,4),   rgb(150,70,10), rgb(255,150,40),rgb(255,235,190)],
        "daily":      [rgb(4,16,44),   rgb(10,70,180), rgb(40,190,255),rgb(210,245,255)],
        "repeat":     [rgb(10,26,10),  rgb(30,110,40), rgb(140,230,90),rgb(240,255,210)],
        // Bundle191 mood tiles: one fixed A palette per mood.
        "slow-morning":   [rgb(26,16,8),  rgb(150,80,30), rgb(255,170,80), rgb(255,240,210)],
        "locked-in":      [rgb(6,14,26),  rgb(20,70,140), rgb(60,160,255), rgb(210,240,255)],
        "night-drive":    [rgb(8,6,26),  rgb(50,30,140), rgb(140,80,255), rgb(240,220,255)],
        "heartbreak":     [rgb(26,6,18), rgb(120,20,70), rgb(255,80,150), rgb(255,220,235)],
        "gym-mode":       [rgb(20,8,4),  rgb(160,50,10), rgb(255,110,40), rgb(255,235,200)],
        "afrobeats-heat": [rgb(8,22,10), rgb(20,120,50), rgb(80,220,110), rgb(235,255,210)],
    ]
    static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color {
        Color(red: r/255, green: g/255, blue: b/255)
    }
    /// Stable seed (FNV-1a) — same cover on every device/launch.
    static func seed(for key: String) -> UInt64 {
        var h: UInt64 = 1469598103934665603
        for byte in ("themis-cover:" + key).utf8 { h = (h ^ UInt64(byte)) &* 1099511628211 }
        return h
    }
    private func jitter(_ rng: inout UInt64) -> Double {
        rng = rng &* 6364136223846793005 &+ 1442695040888963407
        return Double((rng >> 33) % 1000) / 1000.0 * 0.14 - 0.07
    }

    var body: some View {
        let pal = palette ?? Self.palettes[key] ?? {
            // User playlist seed: pick one of the six A palettes
            // deterministically from the seed, so neighbours differ
            // and the same playlist keeps its cover everywhere.
            let keys = Self.palettes.keys.sorted()
            return Self.palettes[keys[Int(Self.seed(for: key) % UInt64(keys.count))]]!
        }()
        var rng = Self.seed(for: key)
        let basePts: [(Double, Double)] = [(0.18,0.15),(0.85,0.22),(0.25,0.85),(0.88,0.88),(0.52,0.48)]
        let cols = [pal[2], pal[1], pal[0], pal[2], pal[3]]
        let pts = basePts.map { (min(0.95, max(0.05, $0.0 + jitter(&rng))),
                                 min(0.95, max(0.05, $0.1 + jitter(&rng)))) }
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                pal[0]
                ForEach(0..<5, id: \.self) { i in
                    RadialGradient(colors: [cols[i], cols[i].opacity(0)],
                                   center: UnitPoint(x: pts[i].0, y: pts[i].1),
                                   startRadius: 0, endRadius: s * 0.72)
                }
                // dark anchor bottom-left so type sits readable
                LinearGradient(colors: [.clear, pal[0].opacity(0.72)],
                               startPoint: UnitPoint(x: 0.85, y: 0.25),
                               endPoint: UnitPoint(x: 0.1, y: 1))
                grain(size: s)
                if let title {
                    VStack(alignment: .leading, spacing: s * 0.012) {
                        Text("T H E M I S").font(.system(size: s * 0.034, weight: .medium))
                            .foregroundStyle(.white.opacity(0.85))
                        Spacer()
                        Text(title).font(.system(size: s * 0.105, weight: .semibold))
                            .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                        if let sub {
                            Text(sub).font(.system(size: s * 0.042))
                                .foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                        }
                    }
                    .padding(s * 0.07)
                    .frame(width: s, height: s, alignment: .leading)
                }
            }
            .frame(width: s, height: s)
            .clipped()
        }
        .aspectRatio(1, contentMode: .fit)
    }

    /// Seeded monochromatic grain — dithers banding on OLED.
    private func grain(size: CGFloat) -> some View {
        Canvas { ctx, sz in
            var rng = Self.seed(for: key + ":grain")
            for _ in 0..<900 {
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                let x = Double((rng >> 33) % 10000) / 10000.0 * sz.width
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                let y = Double((rng >> 33) % 10000) / 10000.0 * sz.height
                let a = Double((rng >> 20) % 100) / 100.0 * 0.07
                ctx.fill(Path(CGRect(x: x, y: y, width: 1.2, height: 1.2)),
                         with: .color(.white.opacity(a)))
            }
        }
        .blendMode(.overlay)
        .allowsHitTesting(false)
    }
}
