import SwiftUI

/// The palette the web player already uses: near-black ground, one white
/// accent, a dim grey for secondary text. No second accent colour anywhere.
enum Theme {
    static var glass: Bool { Appearance.shared.mode == .glass }

    static var bg: Color { Color(red: 0x0D / 255, green: 0x0D / 255, blue: 0x0F / 255) }
    static var surface: Color {
        glass ? Color.white.opacity(0.07)
              : Color(red: 0x16 / 255, green: 0x16 / 255, blue: 0x1A / 255)
    }
    static var surfaceHi: Color {
        glass ? Color.white.opacity(0.12)
              : Color(red: 0x1F / 255, green: 0x1F / 255, blue: 0x24 / 255)
    }
    static let accent = Color(red: 0xF5 / 255, green: 0xF5 / 255, blue: 0xF7 / 255)
    static let text = Color(red: 0xF4 / 255, green: 0xF4 / 255, blue: 0xF6 / 255)
    static let dim = Color(red: 0x8A / 255, green: 0x8A / 255, blue: 0x93 / 255)
    static var hairline: Color { Color.white.opacity(glass ? 0.10 : 0.07) }

    static var radius: CGFloat { glass ? 16 : 10 }
    static var cardRadius: CGFloat { glass ? 18 : 12 }
}

extension View {
    func screenBackground() -> some View {
        background(
            ZStack {
                Theme.bg
                if Theme.glass {
                    // A soft top wash is what makes the translucent panels
                    // read as glass instead of flat grey.
                    RadialGradient(colors: [Color.white.opacity(0.07), .clear],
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
                Artwork(url: track.artURL(size: 640))
                    .frame(width: width, height: width)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                Text(track.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Track row used in queues, search results and playlists.
struct TrackRow: View {
    let track: Track
    var playing: Bool = false
    var onPlay: () -> Void

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 12) {
                Artwork(url: track.artURL(size: 240))
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(playing ? Theme.accent : Theme.text)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let ms = track.durationMs, ms > 0 {
                    Text(Self.clock(Double(ms) / 1000))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Theme.dim)
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
