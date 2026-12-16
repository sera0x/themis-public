import SwiftUI

/// Instagram-style bubble floating over an avatar, with the two little
/// tail dots. The profile's own bubble is Now Playing only -- never a
/// note; the notes tray (inbox, and profile once social is revealed)
/// carries a friend's song/line in the same bubble.
struct AvatarBubble: View {
    let bubble: String
    var bubbleSub: String = ""
    let name: String
    var picture: String = ""
    var avatarSize: CGFloat = 56
    var dimBubble: Bool = false
    var avatarName: String = ""

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 1) {
                Text(bubble)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(dimBubble ? Theme.dim : Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                if !bubbleSub.isEmpty {
                    Text(bubbleSub)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(minHeight: 34)
            .background(Theme.surfaceHi, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 1))
            Circle().fill(Theme.surfaceHi).frame(width: 9, height: 9)
                .offset(x: -avatarSize * 0.22, y: -2)
            Circle().fill(Theme.surfaceHi).frame(width: 5, height: 5)
                .offset(x: -avatarSize * 0.30, y: -1)
            ZStack {
                Circle().fill(Theme.surfaceHi).frame(width: avatarSize, height: avatarSize)
                if !picture.isEmpty, let url = API.mediaURL(picture) {
                    Artwork(url: url)
                        .frame(width: avatarSize, height: avatarSize)
                        .clipShape(Circle())
                } else {
                    Text(String((avatarName.isEmpty ? name : avatarName).prefix(1)).uppercased())
                        .font(.system(size: avatarSize * 0.4, weight: .bold))
                        .foregroundStyle(Theme.text)
                }
            }
            Text(name)
                .font(.system(size: 12))
                .foregroundStyle(Theme.dim)
                .lineLimit(1)
                .padding(.top, 5)
        }
        .frame(width: 92)
    }
}

/// The profile bubble: what is playing right now, labelled Now Playing,
/// nothing else. Callers only show it while a song is actually playing,
/// so it updates as the song changes and clears on pause/stop.
struct NowPlayingBubble: View {
    let title: String
    let artist: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("NOW PLAYING")
                .font(.system(size: 8.5, design: .monospaced))
                .tracking(1.4)
                .foregroundStyle(Theme.dim)
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            if !artist.isEmpty {
                Text(artist)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.surfaceHi, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Theme.hairline, lineWidth: 1))
        .accessibilityLabel("Now playing \(title) by \(artist)")
    }
}

extension FriendNote {
    /// Bubble carries the line if there is one, else the song.
    var bubbleText: String? {
        if !text.isEmpty { return text }
        if !title.isEmpty { return "♪ \(title)" }
        return nil
    }
    var bubbleSub: String {
        guard !text.isEmpty, !title.isEmpty else { return "" }
        return "♪ \(title)"
    }
}
