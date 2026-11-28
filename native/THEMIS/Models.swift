import Foundation

/// One playable row of the catalogue. The server sends more than this, but the
/// player only ever needs these fields, and every one of them may be missing on
/// an imported or unstable upload, so all decoding is defensive.
struct Track: Identifiable, Codable, Hashable {
    let id: String
    let videoId: String?
    let title: String
    let artist: String
    let album: String?
    let durationMs: Int?
    let thumbnail: String?
    let thumbnailHD: String?
    let reason: String?

    enum CodingKeys: String, CodingKey {
        case id, title, artist, album, thumbnail, reason
        case videoId = "video_id"
        case durationMs = "duration_ms"
        case thumbnailHD = "thumbnail_hd"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = try c.decodeIfPresent(String.self, forKey: .id)
        let video = try c.decodeIfPresent(String.self, forKey: .videoId)
        id = rawId ?? video ?? UUID().uuidString
        videoId = video
        title = (try c.decodeIfPresent(String.self, forKey: .title)) ?? "Unknown"
        artist = (try c.decodeIfPresent(String.self, forKey: .artist)) ?? "Unknown Artist"
        album = try c.decodeIfPresent(String.self, forKey: .album)
        durationMs = try c.decodeIfPresent(Int.self, forKey: .durationMs)
        thumbnail = try c.decodeIfPresent(String.self, forKey: .thumbnail)
        thumbnailHD = try c.decodeIfPresent(String.self, forKey: .thumbnailHD)
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(videoId, forKey: .videoId)
        try c.encode(title, forKey: .title)
        try c.encode(artist, forKey: .artist)
        try c.encodeIfPresent(album, forKey: .album)
        try c.encodeIfPresent(durationMs, forKey: .durationMs)
        try c.encodeIfPresent(thumbnail, forKey: .thumbnail)
        try c.encodeIfPresent(thumbnailHD, forKey: .thumbnailHD)
    }

    /// Square, server-processed cover at the size asked for. The web player
    /// asked for 768 and drew it blurred behind the UI; here it is the actual
    /// artwork, so it asks for the largest the server will render.
    func artURL(size: Int) -> URL? {
        guard let videoId, !videoId.isEmpty else {
            return thumbnailHD.flatMap(URL.init(string:)) ?? thumbnail.flatMap(URL.init(string:))
        }
        return API.artURL(videoId: videoId, size: size)
    }

    var isPlayable: Bool { !(videoId ?? "").isEmpty }
}

struct Shelf: Identifiable, Codable {
    let id: String
    let title: String
    let subtitle: String?
    let items: [Track]

    enum CodingKeys: String, CodingKey { case id, title, subtitle, items }

    init(id: String, title: String, subtitle: String?, items: [Track]) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.items = items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        title = (try c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        items = (try c.decodeIfPresent([Track].self, forKey: .items)) ?? []
    }
}

struct FeedPayload: Codable {
    let items: [Track]
    let hasMore: Bool?

    enum CodingKeys: String, CodingKey { case items, hasMore = "has_more" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try c.decodeIfPresent([Track].self, forKey: .items)) ?? []
        hasMore = try c.decodeIfPresent(Bool.self, forKey: .hasMore)
    }
}

struct SearchPayload: Codable {
    let results: [Track]
    let similar: [Track]

    enum CodingKeys: String, CodingKey { case results, similar }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        results = (try c.decodeIfPresent([Track].self, forKey: .results)) ?? []
        similar = (try c.decodeIfPresent([Track].self, forKey: .similar)) ?? []
    }
}

struct HomePayload: Codable {
    let shelves: [Shelf]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shelves = (try c.decodeIfPresent([Shelf].self, forKey: .shelves)) ?? []
    }
}

struct PlaylistSummary: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let count: Int
    let cover: String?

    enum CodingKeys: String, CodingKey { case id, name, count, cover }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? "Playlist"
        count = (try c.decodeIfPresent(Int.self, forKey: .count)) ?? 0
        cover = try c.decodeIfPresent(String.self, forKey: .cover)
    }
}

struct LibraryPayload: Codable {
    let liked: PlaylistSummary?
    let playlists: [PlaylistSummary]
    let follows: [String]

    enum CodingKeys: String, CodingKey { case liked, playlists, follows }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        liked = try c.decodeIfPresent(PlaylistSummary.self, forKey: .liked)
        playlists = (try c.decodeIfPresent([PlaylistSummary].self, forKey: .playlists)) ?? []
        follows = (try c.decodeIfPresent([String].self, forKey: .follows)) ?? []
    }
}

struct PlaylistPayload: Codable {
    let name: String
    let items: [Track]

    enum CodingKeys: String, CodingKey { case name, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? "Playlist"
        items = (try c.decodeIfPresent([Track].self, forKey: .items)) ?? []
    }
}

struct Me: Codable {
    let username: String
    let displayName: String
    let onboarded: Bool
    let email: String
    let provider: String
    let picture: String

    enum CodingKeys: String, CodingKey {
        case username, onboarded, email, provider, picture
        case displayName = "display_name"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        username = (try c.decodeIfPresent(String.self, forKey: .username)) ?? "personal"
        displayName = (try c.decodeIfPresent(String.self, forKey: .displayName)) ?? username
        onboarded = (try c.decodeIfPresent(Bool.self, forKey: .onboarded)) ?? true
        email = (try c.decodeIfPresent(String.self, forKey: .email)) ?? ""
        provider = (try c.decodeIfPresent(String.self, forKey: .provider)) ?? ""
        picture = (try c.decodeIfPresent(String.self, forKey: .picture)) ?? ""
    }
}

/// A playlist that lives in the connected YouTube Music account.
struct YtPlaylist: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let count: Int
    let author: String
    let thumbnail: String?

    enum CodingKeys: String, CodingKey { case id, title, count, author, thumbnail }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        title = (try c.decodeIfPresent(String.self, forKey: .title)) ?? "Playlist"
        count = (try c.decodeIfPresent(Int.self, forKey: .count)) ?? 0
        author = (try c.decodeIfPresent(String.self, forKey: .author)) ?? ""
        thumbnail = try c.decodeIfPresent(String.self, forKey: .thumbnail)
    }
}

struct YtPlaylistPayload: Codable {
    let available: Bool
    let items: [YtPlaylist]
    let reason: String?

    enum CodingKeys: String, CodingKey { case available, items, reason }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = (try c.decodeIfPresent(Bool.self, forKey: .available)) ?? false
        items = (try c.decodeIfPresent([YtPlaylist].self, forKey: .items)) ?? []
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
    }
}

struct YtImportPayload: Codable {
    let imported: Int
    let playlist: ImportedPlaylist

    struct ImportedPlaylist: Codable {
        let title: String

        enum CodingKeys: String, CodingKey { case title }

        init(title: String) { self.title = title }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = (try c.decodeIfPresent(String.self, forKey: .title)) ?? "Playlist"
        }
    }

    enum CodingKeys: String, CodingKey { case imported, playlist }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        imported = (try c.decodeIfPresent(Int.self, forKey: .imported)) ?? 0
        playlist = (try c.decodeIfPresent(ImportedPlaylist.self, forKey: .playlist))
            ?? ImportedPlaylist(title: "Playlist")
    }
}
