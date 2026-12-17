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
    /// Song-card bubble (inbox note): cover art beside title/artist.
    /// A note is a shared song, never a thought, so the bubble reads
    /// as a little song card over the avatar.
    var songArtwork: URL? = nil
    var isSongCard: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                if isSongCard {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.white.opacity(0.12))
                            .frame(width: 32, height: 32)
                        if let songArtwork {
                            Artwork(url: songArtwork)
                                .frame(width: 32, height: 32)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        } else {
                            WebIcon(name: .musical_notes, size: 16)
                                .foregroundStyle(Theme.text)
                        }
                    }
                }
                VStack(alignment: isSongCard ? .leading : .center, spacing: 1) {
                    Text(bubble)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(dimBubble ? Theme.dim : Theme.text)
                        .lineLimit(2)
                        .multilineTextAlignment(isSongCard ? .leading : .center)
                    if !bubbleSub.isEmpty {
                        Text(bubbleSub)
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.dim)
                            .lineLimit(1)
                    }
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
        .frame(width: isSongCard ? 132 : 92)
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
    /// A set note is a shared song and wins over any text riding
    /// along; a note with only text still shows that text in the
    /// tray (Android parity) -- other people's notes must never
    /// vanish or render as a blank/music-icon bubble. Blank and
    /// bare-note-glyph text is not content.
    var hasSong: Bool { !title.isEmpty || !videoId.isEmpty }
    var hasText: Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != "♪" && trimmed != "🎵"
    }
    var hasContent: Bool { hasSong || hasText }
    var bubbleText: String? {
        if hasSong { return title.isEmpty ? "♪ Song" : title }
        return hasText ? text : nil
    }
    var bubbleSub: String { hasSong ? artist : "" }
    var songArtwork: URL? {
        if let url = API.mediaURL(thumbnail) { return url }
        return videoId.isEmpty ? nil : API.artURL(videoId: videoId, size: 256)
    }
    var track: Track? {
        guard hasSong else { return nil }
        return Track(id: videoId.isEmpty ? title : videoId,
                     videoId: videoId.isEmpty ? nil : videoId,
                     title: title.isEmpty ? "Song" : title,
                     artist: artist)
    }
}
