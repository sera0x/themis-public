import Foundation

extension String {
    /// The artist name as a person would write it. YouTube channel
    /// names leak in as "datfootdive - Topic" / "DrakeVEVO" /
    /// "Artist - VEVO" and no screen may show that furniture.
    /// Central helper: Track init/decode, ArtistRef, ArtistView and
    /// every route into an artist page run names through here.
    var themisArtist: String {
        var out = trimmingCharacters(in: .whitespacesAndNewlines)
        let suffixes = [" - topic", " - vevo", " vevo", "vevo"]
        var stripped = true
        while stripped {
            stripped = false
            let lower = out.lowercased()
            for suffix in suffixes where lower.hasSuffix(suffix) {
                let cut = String(out.dropLast(suffix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "-–— "))
                // Never strip an artist literally named "Vevo" to "".
                guard !cut.isEmpty else { continue }
                out = cut
                stripped = true
                break
            }
        }
        return out
    }

    /// Primary artist identity: featured credit stays on Track.artist
    /// display, but artist pages/follows/queries use only the lead.
    /// "Rick Ross ft. Drake" -> "Rick Ross"; duo names with & intact.
    var themisPrimaryArtist: String {
        var out = themisArtist
        // Bracketed featuring clause anywhere: "(feat. X)", "[ft. X]"
        if let r = out.range(of: #"[\(\[]\s*(?:feat\.?|ft\.?|featuring)\b[^\]\)]*[\)\]]"#, options: [.regularExpression, .caseInsensitive]) {
            out.removeSubrange(r)
        }
        // Trailing featuring suffix.
        if let r = out.range(of: #"\s+(?:feat\.?|ft\.?|featuring)\s+.+$"#, options: [.regularExpression, .caseInsensitive]) {
            out.removeSubrange(r)
        }
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-–—, "))
        return out.isEmpty ? themisArtist : out
    }

    /// True when this artist string carries no identity: empty or an
    /// Unknown placeholder. Refill tracks like that are rejected --
    /// they are how unrelated songs drift into a queue.
    var isUnknownArtist: Bool {
        let clean = themisArtist.lowercased()
        return clean.isEmpty || clean == "unknown" || clean == "unknown artist"
    }
}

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
    let bpm: Double?
    let genre: String?
    let genreFamily: String?
    let gate: String?
    /// Server match confidence 0...1, only when sent. Never invented.
    let confidence: Double?
    // Algo 8-15 fields, all optional/server-sent only. Unknown is
    // neutral in ranking -- the client never invents these values.
    let energy: Double?          // 8: 0...1
    let camelot: String?         // 9: e.g. "8A"
    let musicalKey: String?      // 9: e.g. "F# minor"
    let explicit: Bool?          // 14
    let language: String?        // 15: e.g. "en"
    let familiar: Bool?          // 10: server familiarity verdict
    let playCount: Int?          // 10/12
    let lastPlayedAt: Double?    // 12: epoch seconds
    /// Official music-video id when the server knows it: the
    /// muted Discover video layer prefers it over videoId.
    let omvVideoId: String?

    enum CodingKeys: String, CodingKey {
        case id, title, artist, album, thumbnail, reason
        case videoId = "video_id"
        case durationMs = "duration_ms"
        case thumbnailHD = "thumbnail_hd"
        case bpm, genre, gate, confidence, energy, camelot, explicit
        case language, familiar
        case genreFamily = "genre_family"
        case musicalKey = "musical_key"
        case playCount = "play_count"
        case lastPlayedAt = "last_played_at"
        case omvVideoId = "omv_video_id"
    }

    /// Build a Track from local data (e.g. a downloaded file), where
    /// there is no JSON to decode. The custom Decodable init below
    /// suppresses the memberwise init, so this restores it.
    init(id: String, videoId: String?, title: String, artist: String,
         album: String? = nil, durationMs: Int? = nil,
         thumbnail: String? = nil, thumbnailHD: String? = nil,
         reason: String? = nil, bpm: Double? = nil,
         genre: String? = nil, genreFamily: String? = nil,
         gate: String? = nil, confidence: Double? = nil,
         energy: Double? = nil, camelot: String? = nil,
         musicalKey: String? = nil, explicit: Bool? = nil,
         language: String? = nil, familiar: Bool? = nil,
         playCount: Int? = nil, lastPlayedAt: Double? = nil,
         omvVideoId: String? = nil) {
        self.id = id
        self.videoId = videoId
        self.title = title
        // Locally built rows (downloads, YouTube search, trending)
        // bypass decode, so clean here too: " - Topic" / VEVO
        // channel furniture never reaches a screen or the queue.
        self.artist = artist.themisArtist
        self.album = album
        // Catalogue trust, with a floor: a <=2s "duration" (Eja
        // showed 0:01) is a broken catalogue value, not a song.
        // Reject it here so no screen can ever render it.
        self.durationMs = (durationMs ?? 0) > 2000 ? durationMs : nil
        self.thumbnail = thumbnail
        self.thumbnailHD = thumbnailHD
        self.reason = reason
        self.bpm = bpm
        self.genre = genre
        self.genreFamily = genreFamily
        self.gate = gate
        self.confidence = confidence.flatMap { (0...1).contains($0) ? $0 : nil }
        self.energy = energy.flatMap { (0...1).contains($0) ? $0 : nil }
        self.camelot = camelot
        self.musicalKey = musicalKey
        self.explicit = explicit
        self.language = language
        self.familiar = familiar
        self.playCount = playCount
        self.lastPlayedAt = lastPlayedAt
        self.omvVideoId = omvVideoId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = try c.decodeIfPresent(String.self, forKey: .id)
        let video = try c.decodeIfPresent(String.self, forKey: .videoId)
        id = rawId ?? video ?? UUID().uuidString
        videoId = video
        title = (try c.decodeIfPresent(String.self, forKey: .title)) ?? "Unknown"
        artist = ((try c.decodeIfPresent(String.self, forKey: .artist)) ?? "Unknown Artist").themisArtist
        album = try c.decodeIfPresent(String.self, forKey: .album)
        let rawMs = try c.decodeIfPresent(Int.self, forKey: .durationMs)
        durationMs = (rawMs ?? 0) > 2000 ? rawMs : nil
        thumbnail = try c.decodeIfPresent(String.self, forKey: .thumbnail)
        thumbnailHD = try c.decodeIfPresent(String.self, forKey: .thumbnailHD)
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
        bpm = try c.decodeIfPresent(Double.self, forKey: .bpm)
        genre = try c.decodeIfPresent(String.self, forKey: .genre)
        genreFamily = try c.decodeIfPresent(String.self, forKey: .genreFamily)
        gate = try c.decodeIfPresent(String.self, forKey: .gate)
        // Accept 0...1 or 0...100; store 0...1.
        let rawConf = try c.decodeIfPresent(Double.self, forKey: .confidence)
        confidence = rawConf.flatMap { v in
            (0...1).contains(v) ? v : ((1...100).contains(v) ? v / 100 : nil)
        }
        let rawEnergy = try c.decodeIfPresent(Double.self, forKey: .energy)
        energy = rawEnergy.flatMap { v in
            (0...1).contains(v) ? v : ((1...100).contains(v) ? v / 100 : nil)
        }
        camelot = try c.decodeIfPresent(String.self, forKey: .camelot)
        musicalKey = try c.decodeIfPresent(String.self, forKey: .musicalKey)
        explicit = try c.decodeIfPresent(Bool.self, forKey: .explicit)
        language = try c.decodeIfPresent(String.self, forKey: .language)
        familiar = try c.decodeIfPresent(Bool.self, forKey: .familiar)
        playCount = try c.decodeIfPresent(Int.self, forKey: .playCount)
        // Accept epoch seconds or milliseconds.
        let rawLast = try c.decodeIfPresent(Double.self, forKey: .lastPlayedAt)
        lastPlayedAt = rawLast.map { $0 > 10_000_000_000 ? $0 / 1000 : $0 }
        omvVideoId = try c.decodeIfPresent(String.self, forKey: .omvVideoId)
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
        try c.encodeIfPresent(reason, forKey: .reason)
        try c.encodeIfPresent(bpm, forKey: .bpm)
        try c.encodeIfPresent(genre, forKey: .genre)
        try c.encodeIfPresent(genreFamily, forKey: .genreFamily)
        try c.encodeIfPresent(gate, forKey: .gate)
        try c.encodeIfPresent(confidence, forKey: .confidence)
        try c.encodeIfPresent(energy, forKey: .energy)
        try c.encodeIfPresent(camelot, forKey: .camelot)
        try c.encodeIfPresent(musicalKey, forKey: .musicalKey)
        try c.encodeIfPresent(explicit, forKey: .explicit)
        try c.encodeIfPresent(language, forKey: .language)
        try c.encodeIfPresent(familiar, forKey: .familiar)
        try c.encodeIfPresent(playCount, forKey: .playCount)
        try c.encodeIfPresent(lastPlayedAt, forKey: .lastPlayedAt)
        try c.encodeIfPresent(omvVideoId, forKey: .omvVideoId)
    }

    /// Square, server-processed cover at the size asked for. The web player
    /// asked for 768 and drew it blurred behind the UI; here it is the actual
    /// artwork, so it asks for the largest the server will render.
    /// Shazam-style correction: uploads named "Artist - Title" by a
    /// channel that is not the artist (Paste Magazine etc.) display
    /// as the real artist/title.
    var displayTitle: String {
        if let r = title.range(of: " - ") { return String(title[r.upperBound...]) }
        return title
    }
    var displayArtist: String {
        if let r = title.range(of: " - ") { return String(title[..<r.lowerBound]).themisArtist }
        return artist.themisArtist
    }

    func artURL(size: Int) -> URL? {
        // Original album art (YTM/Apple square CDN) beats any video frame.
        // But the server payload's thumbnail/thumbnail_hd are themselves
        // /artwork URLs (480/1280): returning thumbnailHD here made every
        // Home card download the 1280 sleeve (up to ~580KB each), which
        // timed out in bulk on mobile data and left blank covers. Only
        // prefer a genuinely external square CDN; otherwise build the
        // /artwork URL at the size the view actually asked for.
        for t in [thumbnailHD, thumbnail] {
            if let t, !t.contains("i.ytimg.com"), !t.contains("/artwork?"),
               !Self.isArtistPhoto(t),
               let u = URL(string: Self.hiResExternal(t, size: size)) { return u }
        }
        guard let videoId, !videoId.isEmpty else {
            return thumbnailHD.flatMap(URL.init(string:)) ?? thumbnail.flatMap(URL.init(string:))
        }
        return API.artURL(videoId: videoId, size: size)
    }

    /// A channel-avatar / artist-photo URL riding in a track's
    /// thumbnail fields (Tems "Replay" showed her photo, not the
    /// song art): Google avatar renditions are "=sNN..." / "-c-k-"
    /// / "/ytc/", never the "=wNN-hNN" square album form. Reject
    /// those as song art so artURL falls through to the
    /// song-specific /artwork?video_id cover. Only when a videoId
    /// exists to fall through to -- with none, the photo is still
    /// better than a blank square (handled by the guard below,
    /// which returns the raw thumbnail).
    static func isArtistPhoto(_ t: String) -> Bool {
        let lower = t.lowercased()
        if lower.contains("/ytc/") || lower.contains("-c-k-") { return true }
        // "=s88", "=s88-c-k-..." avatar sizing, but not "=w..-h..".
        return lower.range(of: #"=s\d+"#, options: .regularExpression) != nil
            && !lower.contains("-h")
    }

    /// External square CDNs encode the rendition in the URL and the
    /// payload often carries a tiny one (YTM =w120-h120, Apple
    /// 100x100bb): returned as-is, Discover stretched 120px over a
    /// full screen -- the blurry-art report. Rewrite to the size
    /// the view asked for (capped at the 3000px master).
    static func hiResExternal(_ t: String, size: Int) -> String {
        let want = min(max(size, 64), 3000)
        var out = t
        // googleusercontent: =w120-h120 / =s88 / =w120-h120-l90-rj
        out = out.replacingOccurrences(
            of: #"=w\d+-h\d+"#, with: "=w\(want)-h\(want)",
            options: .regularExpression)
        out = out.replacingOccurrences(
            of: #"=s\d+"#, with: "=s\(want)",
            options: .regularExpression)
        // Apple mzstatic: 100x100bb.jpg
        out = out.replacingOccurrences(
            of: #"/\d+x\d+bb"#, with: "/\(want)x\(want)bb",
            options: .regularExpression)
        return out
    }

    /// Covers to try when the server's /artwork has none for this video.
    var artFallbacks: [URL?] {
        // Fast CDN frame first; the 1280 server sleeve is last resort,
        // not the first fallback a struggling connection must pull.
        var list: [URL?] = []
        if let videoId, !videoId.isEmpty {
            // Strip yt:/ytm: prefixes like artURL does: a prefixed
            // id in the ytimg path 404s, so the fallback never
            // rescued a blank cover for cached/imported rows.
            var vid = videoId
            for pre in ["ytm:", "yt:"] where vid.hasPrefix(pre) {
                vid = String(vid.dropFirst(pre.count)); break
            }
            // Bundle 185 instant art: row size first -- the 240
            // cover already on screen is a cache hit, so hero/
            // miniplayer seed instantly instead of letter tile
            // while 768 downloads. Then 480, then CDN frame.
            list.append(artURL(size: 240))
            list.append(API.artURL(videoId: vid, size: 480))
            list.append(URL(string: "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg"))
        }
        list.append(thumbnail.flatMap(URL.init(string:)))
        list.append(thumbnailHD.flatMap(URL.init(string:)))
        return list
    }

    /// (FIX 7) A copy with the length replaced. The row a track is
    /// played from can be a cached copy (saved queue, Home shelves,
    /// Library payload) whose duration the server has since corrected;
    /// the player adopts the server value and rewrites its queue row.
    func replacingDuration(_ ms: Int?) -> Track {
        Track(id: id, videoId: videoId, title: title, artist: artist,
              album: album, durationMs: ms, thumbnail: thumbnail,
              thumbnailHD: thumbnailHD, reason: reason, bpm: bpm,
              genre: genre, genreFamily: genreFamily, gate: gate,
              confidence: confidence, energy: energy, camelot: camelot,
              musicalKey: musicalKey, explicit: explicit,
              language: language, familiar: familiar,
              playCount: playCount, lastPlayedAt: lastPlayedAt)
    }

    var isPlayable: Bool { !(videoId ?? "").isEmpty }

    /// Honest why-this-song line, human words only (build 104).
    /// The server reason sometimes carries the recommender's own
    /// plumbing -- "gated fallback", a confidence percentage, a
    /// gate/score verdict -- and that used to render verbatim under
    /// the title, plus a "% match" the client appended itself.
    /// None of that is a reason a listener can use, so: no
    /// percentage is ever shown, internal segments are dropped,
    /// and a reason that is ONLY plumbing shows nothing at all
    /// rather than an invented line. A human reason ("because
    /// you liked X", "more from Tems") passes through untouched.
    var honestReasonLine: String? {
        let raw = reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if raw.isEmpty { return nil }
        // Internal vocabulary: a segment naming the mechanism
        // instead of the music is not shown.
        let internalMarkers = [
            "gated", "fallback", "confidence", "score",
            "bpm", "camelot", "genre family", "coherent",
            "radio seed", "seed track", "horizon", "refill",
            "similarity", "match %", "% match",
        ]
        // Reasons arrive as one line, sometimes "human · internal"
        // or "internal: human". Split on the separators the server
        // uses and keep only the human segments.
        var segments: [String] = [raw]
        for separator in [" · ", " | "] {
            segments = segments.flatMap { $0.components(separatedBy: separator) }
        }
        let human = segments.compactMap { segment -> String? in
            var s = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            // "fallback: more from Tems" -- drop the label, keep
            // the words after it when they are human.
            if let colon = s.firstIndex(of: ":") {
                let label = s[..<colon].lowercased()
                if internalMarkers.contains(where: { label.contains($0) }) {
                    s = String(s[s.index(after: colon)...])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            // A bare percentage ("73%", "73% match") is a score,
            // not a reason.
            s = s.replacingOccurrences(
                of: "\\(?\\d+(\\.\\d+)?\\s*%\\s*(match)?\\)?",
                with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty { return nil }
            let lower = s.lowercased()
            if internalMarkers.contains(where: { lower.contains($0) }) { return nil }
            return s
        }
        if human.isEmpty { return nil }
        return human.joined(separator: " · ")
    }
}

/// One artist in a "Your favorite artists" row: the name plus the
/// video id of their top track, so the app can build the circle art.
struct ShelfArtist: Codable {
    let name: String
    let videoId: String?

    enum CodingKeys: String, CodingKey { case name, videoId = "video_id" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = ((try c.decodeIfPresent(String.self, forKey: .name)) ?? "").themisArtist
        videoId = try c.decodeIfPresent(String.self, forKey: .videoId)
    }
}

struct Shelf: Identifiable, Codable {
    let id: String
    let title: String
    let subtitle: String?
    let items: [Track]
    /// "this_is" | "radio" | "daily_mix" | "top_mix" | "album" | "artist_row"
    let kind: String?
    /// Shelves sharing a group render as one card row under this header.
    let group: String?
    let artist: String?
    let similarArtists: [String]?
    let artists: [ShelfArtist]?
    let album: String?

    enum CodingKeys: String, CodingKey {
        case id, title, subtitle, items, kind, group, artist
        case similarArtists = "similar_artists"
        case artists, album
    }

    init(id: String, title: String, subtitle: String?, items: [Track]) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.items = items
        kind = nil
        group = nil
        artist = nil
        similarArtists = nil
        artists = nil
        album = nil
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        title = (try c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        items = (try c.decodeIfPresent([Track].self, forKey: .items)) ?? []
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
        group = try c.decodeIfPresent(String.self, forKey: .group)
        artist = (try c.decodeIfPresent(String.self, forKey: .artist))?.themisArtist
        similarArtists = try c.decodeIfPresent([String].self, forKey: .similarArtists)
        artists = try c.decodeIfPresent([ShelfArtist].self, forKey: .artists)
        album = try c.decodeIfPresent(String.self, forKey: .album)
    }
}

/// Per-mini-set DJ metadata (Claude DJ spec, server pools/quotas
/// lane): commentary to speak before the set plus the diagnostic
/// counts. Every field optional and decoded under several alias
/// keys, so an old server that sends none of this still decodes
/// and the client generates its own set commentary instead.
struct DJSetMeta: Codable {
    let setNumber: Int?
    let commentary: String?
    let diagnostic: String?
    let familiar: Int?
    let forgotten: Int?
    let newCount: Int?
    let blocked24h: Int?
    let trackCount: Int?
    let trackIds: [String]?

    init(setNumber: Int? = nil, commentary: String? = nil,
         diagnostic: String? = nil, familiar: Int? = nil,
         forgotten: Int? = nil, newCount: Int? = nil,
         blocked24h: Int? = nil, trackCount: Int? = nil,
         trackIds: [String]? = nil) {
        self.setNumber = setNumber
        self.commentary = commentary
        self.diagnostic = diagnostic
        self.familiar = familiar
        self.forgotten = forgotten
        self.newCount = newCount
        self.blocked24h = blocked24h
        self.trackCount = trackCount
        self.trackIds = trackIds
    }

    enum CodingKeys: String, CodingKey {
        case setNumber = "set", commentary, diagnostic, familiar
        case forgotten, newCount = "new", blocked24h = "blocked_24h"
        case trackCount = "count", trackIds = "track_ids"
    }

    private enum FlexKeys: String, CodingKey {
        case set, setIndex = "set_index", index, n, commentary, line, text
        case djCommentary = "dj_commentary", setCommentary = "set_commentary"
        case diagnostic, diagnostics, familiar, forgotten, new
        case newCount = "new_count", blocked24h = "blocked_24h"
        case blocked24 = "blocked24h", blocked, count, size
        case trackCount = "track_count", trackIds = "track_ids", ids
        case counts, pools, quota, items, speak
    }

    private struct Counts: Decodable {
        let familiar: Int?
        let forgotten: Int?
        let new: Int?
        let newCount: Int?
        let blocked24h: Int?
        enum CodingKeys: String, CodingKey {
            case familiar, forgotten, new
            case newCount = "new_count"
            case blocked24h = "blocked_24h"
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func int(_ k: CodingKeys) -> Int? {
                let outer = try? c.decodeIfPresent(Int.self, forKey: k)
                return outer ?? nil
            }
            familiar = int(.familiar)
            forgotten = int(.forgotten)
            new = int(.new)
            newCount = int(.newCount)
            blocked24h = int(.blocked24h)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKeys.self)
        func int(_ keys: [FlexKeys]) -> Int? {
            for k in keys {
                let outer = try? c.decodeIfPresent(Int.self, forKey: k)
                if let v = outer ?? nil { return v }
            }
            return nil
        }
        func str(_ keys: [FlexKeys]) -> String? {
            for k in keys {
                let outer = try? c.decodeIfPresent(String.self, forKey: k)
                if let v = outer ?? nil, !v.isEmpty { return v }
            }
            return nil
        }
        let nested = (try? c.decodeIfPresent(Counts.self, forKey: .counts)) ?? nil
            ?? (try? c.decodeIfPresent(Counts.self, forKey: .pools)) ?? nil
            ?? (try? c.decodeIfPresent(Counts.self, forKey: .quota)) ?? nil
        setNumber = int([.set, .setIndex, .index, .n])
        commentary = str([.commentary, .djCommentary, .setCommentary, .line, .text])
        diagnostic = str([.diagnostic, .diagnostics])
        familiar = int([.familiar]) ?? nested?.familiar
        forgotten = int([.forgotten]) ?? nested?.forgotten
        newCount = int([.new, .newCount]) ?? nested?.new ?? nested?.newCount
        blocked24h = int([.blocked24h, .blocked24, .blocked]) ?? nested?.blocked24h
        // /dj/feed sets carry items[] (full tracks, dj_pool/
        // dj_set on each) + speak flag; size/ids from items so
        // 4/3 mini-set boundaries land exactly. speak=false
        // (talk less/off) means commentary is null server-side.
        struct ItemRef: Decodable { let id: String }
        let itemRefs = (try? c.decodeIfPresent(
            [ItemRef].self, forKey: .items)) ?? nil
        trackCount = int([.trackCount, .count, .size])
            ?? itemRefs?.count
        trackIds = (try? c.decodeIfPresent([String].self, forKey: .trackIds)) ?? nil
            ?? (try? c.decodeIfPresent([String].self, forKey: .ids)) ?? nil
            ?? itemRefs?.map(\.id)
    }

    /// `set N: familiar a / forgotten b / new c, blocked-24h d`.
    /// A server diagnostic string wins verbatim; counts build the
    /// same line; no counts and no string means no line (the UI
    /// shows nothing rather than invented machinery copy).
    func diagnosticLine(set fallbackSet: Int) -> String? {
        if let diagnostic, !diagnostic.isEmpty { return diagnostic }
        guard familiar != nil || forgotten != nil || newCount != nil
                || blocked24h != nil else { return nil }
        var line = "set \(setNumber ?? fallbackSet): familiar \(familiar ?? 0)"
            + " / forgotten \(forgotten ?? 0) / new \(newCount ?? 0)"
        if let blocked24h { line += ", blocked-24h \(blocked24h)" }
        return line
    }
}

/// Shared decode for the optional DJ fields a feed/mood payload
/// may carry at top level (sets array, or a single commentary /
/// diagnostic for the first set). Absent on an old server.
enum DJMetaDecode {
    private enum Keys: String, CodingKey {
        case sets, miniSets = "mini_sets", minisets, djSets = "dj_sets"
        case commentary, djCommentary = "dj_commentary"
        case setCommentary = "set_commentary"
        case diagnostic, diagnostics, djDiagnostic = "dj_diagnostic"
    }

    static func metas(from decoder: Decoder) -> [DJSetMeta] {
        guard let c = try? decoder.container(keyedBy: Keys.self) else { return [] }
        for k in [Keys.sets, .miniSets, .minisets, .djSets] {
            let outer = try? c.decodeIfPresent([DJSetMeta].self, forKey: k)
            if let v = outer ?? nil, !v.isEmpty { return v }
        }
        var commentary: String?
        for k in [Keys.commentary, .djCommentary, .setCommentary] {
            let outer = try? c.decodeIfPresent(String.self, forKey: k)
            if let v = outer ?? nil, !v.isEmpty { commentary = v; break }
        }
        var diagnostic: String?
        for k in [Keys.diagnostic, .diagnostics, .djDiagnostic] {
            let outer = try? c.decodeIfPresent(String.self, forKey: k)
            if let v = outer ?? nil, !v.isEmpty { diagnostic = v; break }
        }
        if commentary != nil || diagnostic != nil {
            return [DJSetMeta(setNumber: 1, commentary: commentary,
                              diagnostic: diagnostic)]
        }
        return []
    }
}

struct FeedPayload: Codable {
    let items: [Track]
    let hasMore: Bool?
    /// Per-set DJ commentary/diagnostic metadata, when the server
    /// sends it. Empty on an old server; DJ then generates lines.
    let djSets: [DJSetMeta]

    enum CodingKeys: String, CodingKey {
        case items, hasMore = "has_more", djSets = "sets"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try c.decodeIfPresent([Track].self, forKey: .items)) ?? []
        hasMore = try c.decodeIfPresent(Bool.self, forKey: .hasMore)
        djSets = DJMetaDecode.metas(from: decoder)
    }
}

/// One live search suggestion (the mod's list under the bar).
struct Suggestion: Codable, Hashable {
    let text: String
    let kind: String
}

struct SuggestPayload: Codable {
    let suggestions: [Suggestion]
}

struct SearchPayload: Codable {
    let results: [Track]
    let similar: [Track]
    /// The best match the server ranked, which is what the artist card and the
    /// "more from this artist" section are built from.
    let seed: Track?
    let artistTracks: [Track]
    /// True only when the seed artist's own name matches the query. The top
    /// artist card is hidden when this is false, so a title match ("Afro
    /// Soul") can no longer promote that song's artist to the card.
    let artistMatch: Bool
    /// Other versions of the seed song (remixes, instrumentals, live).
    /// (dt/150) The server's "More releases" grouping.
    let versions: [Track]

    enum CodingKeys: String, CodingKey {
        case results, similar, seed
        case artistTracks = "artist_tracks"
        case artistMatch = "artist_match"
        case versions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        results = (try c.decodeIfPresent([Track].self, forKey: .results)) ?? []
        similar = (try c.decodeIfPresent([Track].self, forKey: .similar)) ?? []
        seed = try c.decodeIfPresent(Track.self, forKey: .seed)
        versions = (try c.decodeIfPresent([Track].self, forKey: .versions)) ?? []
        artistTracks = (try c.decodeIfPresent([Track].self, forKey: .artistTracks)) ?? []
        artistMatch = (try c.decodeIfPresent(Bool.self, forKey: .artistMatch)) ?? false
    }

    /// Memberwise init so API.search can return a merged payload (local
    /// results + YouTube results) without re-encoding. The custom
    /// Decodable init above suppresses the default memberwise init.
    init(results: [Track], similar: [Track], seed: Track?,
         artistTracks: [Track], artistMatch: Bool, versions: [Track]) {
        self.results = results
        self.similar = similar
        self.seed = seed
        self.artistTracks = artistTracks
        self.artistMatch = artistMatch
        self.versions = versions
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
    let preset: String?
    let collab: Bool
    let collabCode: String?
    let owner: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, count, cover, preset, collab, owner
        case collabCode = "collab_code"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? "Playlist"
        count = (try c.decodeIfPresent(Int.self, forKey: .count)) ?? 0
        cover = try c.decodeIfPresent(String.self, forKey: .cover)
        preset = try c.decodeIfPresent(String.self, forKey: .preset)
        collab = (try c.decodeIfPresent(Bool.self, forKey: .collab)) ?? false
        collabCode = try c.decodeIfPresent(String.self, forKey: .collabCode)
        owner = (try c.decodeIfPresent(Bool.self, forKey: .owner)) ?? true
    }
}

/// The server sends follows as objects ({"name": ...}); older payloads
/// sent plain strings. Accept both, so a follow can never break the library.
struct PrivacyState: Codable {
    struct Flags: Codable {
        let showRecent: Bool
        let showFollows: Bool
        let showActivity: Bool
        let privateAccount: Bool
        let ghost: Bool
        let hideLists: Bool
        /// Who may DM you: "followers" (people you follow) or
        /// "everyone". Server default followers (2026-12-21).
        let messages: String
        enum CodingKeys: String, CodingKey {
            case showRecent = "show_recent"
            case showFollows = "show_follows"
            case showActivity = "show_activity"
            case privateAccount = "private_account"
            case ghost, hideLists = "hide_lists"
            case messages
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            showRecent = try c.decodeIfPresent(Bool.self, forKey: .showRecent) ?? true
            showFollows = try c.decodeIfPresent(Bool.self, forKey: .showFollows) ?? true
            showActivity = try c.decodeIfPresent(Bool.self, forKey: .showActivity) ?? true
            privateAccount = try c.decodeIfPresent(Bool.self, forKey: .privateAccount) ?? false
            ghost = try c.decodeIfPresent(Bool.self, forKey: .ghost) ?? false
            hideLists = try c.decodeIfPresent(Bool.self, forKey: .hideLists) ?? false
            messages = try c.decodeIfPresent(String.self, forKey: .messages) ?? "followers"
        }
    }
    let privacy: Flags
    let blocked: [String]
}

struct NowPlayingInfo: Codable {
    let title: String
    let artist: String
    let videoId: String
    enum CodingKeys: String, CodingKey {
        case title, artist
        case videoId = "video_id"
    }
}

/// One row of a followers/following list. The server mixes people and
/// followed artists in Following (`type` tells them apart); Followers
/// are people only. Artists carry their name in both `name` and
/// `handle`, people carry `display_name` + `handle`.
struct SocialListItem: Codable, Identifiable, Hashable {
    let type: String
    let handle: String?
    let displayName: String?
    let name: String?
    let picture: String

    var id: String { "\(type):\(handle ?? name ?? displayName ?? "")" }
    var isArtist: Bool { type == "artist" }
    /// Row title: the artist's name, or the person's display name.
    var title: String {
        let candidates = isArtist ? [name, displayName, handle]
                                  : [displayName, handle, name]
        return candidates.compactMap { $0 }.first { !$0.isEmpty } ?? ""
    }
    /// Row subtitle: "Artist" for artists, "@handle" for people.
    var subtitle: String {
        if isArtist { return "Artist" }
        if let handle, !handle.isEmpty { return "@\(handle)" }
        return ""
    }
    /// Name to open the artist page with.
    var artistName: String { title }

    init(type: String, handle: String? = nil, displayName: String? = nil,
         name: String? = nil, picture: String = "") {
        self.type = type
        self.handle = handle
        self.displayName = displayName
        self.name = name
        self.picture = picture
    }

    enum CodingKeys: String, CodingKey {
        case type, handle, name, picture
        case displayName = "display_name"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = (try c.decodeIfPresent(String.self, forKey: .type)) ?? "user"
        handle = try c.decodeIfPresent(String.self, forKey: .handle)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        picture = (try c.decodeIfPresent(String.self, forKey: .picture)) ?? ""
    }
}

struct SocialProfile: Codable, Identifiable {
    var id: String { handle }
    let handle: String
    let displayName: String
    let picture: String
    let followersCount: Int
    /// People + followed artists (the server merges artists in here;
    /// there is no separate Artists count any more).
    let followingCount: Int
    let followers: [String]
    let following: [String]
    /// Tappable list rows. Optional on the wire for back-compat with
    /// older servers: missing decodes as [], and `followersList` /
    /// `followingList` then fall back to the handle arrays above.
    /// Also [] when the account hides its lists (counts still show).
    let followersItems: [SocialListItem]
    let followingItems: [SocialListItem]
    let isFollowing: Bool
    let followsYou: Bool
    let privateAccount: Bool
    /// Top/seed artists (the "TOP ARTISTS" line), NOT followed artists.
    let artists: [String]
    /// Live bubble: what they are playing right now, nil when stopped.
    let nowPlaying: NowPlayingInfo?
    /// /social/me only: inbox revealed (followed someone new, or
    /// received a first incoming message). Nil on other profiles.
    let socialRevealed: Bool?
    /// Server message gate for the viewer (2026-12-21): false =
    /// composer must not be offered. Defaults true when absent so
    /// an older server never locks the composer.
    let canMessage: Bool
    let messageGate: String

    /// Rows for the Followers list page.
    var followersList: [SocialListItem] {
        if !followersItems.isEmpty { return Self.deduped(followersItems) }
        return Self.deduped(followers.map { SocialListItem(type: "user", handle: $0, displayName: $0) })
    }
    /// Rows for the Following list page (people + artists, as sent).
    var followingList: [SocialListItem] {
        if !followingItems.isEmpty { return Self.deduped(followingItems) }
        return Self.deduped(following.map { SocialListItem(type: "user", handle: $0, displayName: $0) })
    }

    private static func deduped(_ items: [SocialListItem]) -> [SocialListItem] {
        var seen = Set<String>()
        var out: [SocialListItem] = []
        for item in items where seen.insert(item.id).inserted {
            out.append(item)
        }
        return out
    }

    enum CodingKeys: String, CodingKey {
        case handle, picture, followers, following, artists
        case nowPlaying = "now_playing"
        case displayName = "display_name"
        case followersCount = "followers_count"
        case followingCount = "following_count"
        case followersItems = "followers_items"
        case followingItems = "following_items"
        case isFollowing = "is_following"
        case followsYou = "follows_you"
        case privateAccount = "private_account"
        case socialRevealed = "social_revealed"
        case canMessage = "can_message"
        case messageGate = "message_gate"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        handle = (try c.decodeIfPresent(String.self, forKey: .handle)) ?? ""
        displayName = (try c.decodeIfPresent(String.self, forKey: .displayName)) ?? handle
        picture = (try c.decodeIfPresent(String.self, forKey: .picture)) ?? ""
        let decodedFollowers = (try c.decodeIfPresent([String].self, forKey: .followers)) ?? []
        let decodedFollowing = (try c.decodeIfPresent([String].self, forKey: .following)) ?? []
        let decodedFollowersItems = ((try? c.decodeIfPresent([SocialListItem].self, forKey: .followersItems)) ?? nil) ?? []
        let decodedFollowingItems = ((try? c.decodeIfPresent([SocialListItem].self, forKey: .followingItems)) ?? nil) ?? []
        followers = decodedFollowers
        following = decodedFollowing
        followersItems = decodedFollowersItems
        followingItems = decodedFollowingItems
        followersCount = (try c.decodeIfPresent(Int.self, forKey: .followersCount))
            ?? max(decodedFollowers.count, decodedFollowersItems.count)
        followingCount = (try c.decodeIfPresent(Int.self, forKey: .followingCount))
            ?? max(decodedFollowing.count, decodedFollowingItems.count)
        isFollowing = (try c.decodeIfPresent(Bool.self, forKey: .isFollowing)) ?? false
        followsYou = (try c.decodeIfPresent(Bool.self, forKey: .followsYou)) ?? false
        privateAccount = (try c.decodeIfPresent(Bool.self, forKey: .privateAccount)) ?? false
        artists = (try c.decodeIfPresent([String].self, forKey: .artists)) ?? []
        nowPlaying = (try? c.decodeIfPresent(NowPlayingInfo.self, forKey: .nowPlaying)) ?? nil
        socialRevealed = try c.decodeIfPresent(Bool.self, forKey: .socialRevealed)
        canMessage = (try c.decodeIfPresent(Bool.self, forKey: .canMessage)) ?? true
        messageGate = (try c.decodeIfPresent(String.self, forKey: .messageGate)) ?? ""
    }
}

/// One inbox note from GET /social/notes (set song notes and live
/// notes, yours first). Decoded defensively like ChatMessage and
/// Android's optString parsing: the synthesized decoder required
/// every field on every item, so one item missing e.g. text or
/// picture sank the whole tray. Flat title/artist/video_id win;
/// a nested song/track/live/now_playing object fills gaps.
struct FriendNote: Codable, Identifiable {
    var id: String { handle }
    let handle: String
    let displayName: String
    let picture: String
    let text: String
    let title: String
    let artist: String
    let videoId: String
    let thumbnail: String
    let isSelf: Bool?
    /// "set" = posted 24h note; "live" = now-playing fallback.
    /// Only a set note is clearable / shown as your note.
    let kind: String
    /// Chosen clip (bundle190): start + duration (max 30s) the
    /// poster picked. Nil = whole-song note, preview from hook.
    let clipStartMs: Int?
    let clipDurationMs: Int?
    let likeCount: Int
    let likedByMe: Bool
    enum CodingKeys: String, CodingKey {
        case handle, picture, avatar, text, body, title, artist, kind
        case clipStartMs = "clip_start_ms"
        case clipDurationMs = "clip_duration_ms"
        case likeCount = "like_count"
        case likedByMe = "liked_by_me"
        case thumbnail, cover, song, track, live
        case displayName = "display_name"
        case name
        case videoId = "video_id"
        case isSelf = "is_self"
        case nowPlaying = "now_playing"
    }

    private struct SongPayload: Decodable {
        let title: String?; let artist: String?
        let videoId: String?; let thumbnail: String?
        enum CodingKeys: String, CodingKey {
            case title, artist, thumbnail, cover
            case videoId = "video_id"
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = try c.decodeIfPresent(String.self, forKey: .title)
            artist = try c.decodeIfPresent(String.self, forKey: .artist)
            videoId = try c.decodeIfPresent(String.self, forKey: .videoId)
            thumbnail = try c.decodeIfPresent(String.self, forKey: .thumbnail)
                ?? c.decodeIfPresent(String.self, forKey: .cover)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // First non-empty wins: a present-but-blank flat field
        // must not shadow the nested live song.
        func pick(_ values: String?...) -> String {
            values.compactMap { $0 }.first { !$0.isEmpty } ?? ""
        }
        handle = pick(try c.decodeIfPresent(String.self, forKey: .handle))
        displayName = pick(
            try c.decodeIfPresent(String.self, forKey: .displayName),
            try c.decodeIfPresent(String.self, forKey: .name), handle)
        picture = pick(
            try c.decodeIfPresent(String.self, forKey: .picture),
            try c.decodeIfPresent(String.self, forKey: .avatar))
        text = pick(
            try c.decodeIfPresent(String.self, forKey: .text),
            try c.decodeIfPresent(String.self, forKey: .body))
        var nested: SongPayload? = nil
        for key in [CodingKeys.song, .track, .live, .nowPlaying] {
            if let payload = try? c.decodeIfPresent(SongPayload.self, forKey: key) {
                nested = payload
                break
            }
        }
        title = pick(try c.decodeIfPresent(String.self, forKey: .title),
                     nested?.title)
        artist = pick(try c.decodeIfPresent(String.self, forKey: .artist),
                      nested?.artist)
        videoId = pick(try c.decodeIfPresent(String.self, forKey: .videoId),
                       nested?.videoId)
        thumbnail = pick(
            try c.decodeIfPresent(String.self, forKey: .thumbnail),
            try c.decodeIfPresent(String.self, forKey: .cover),
            nested?.thumbnail)
        if let flag = try c.decodeIfPresent(Bool.self, forKey: .isSelf) {
            isSelf = flag
        } else if let number = (try? c.decodeIfPresent(Int.self, forKey: .isSelf)) ?? nil {
            isSelf = number != 0
        } else {
            isSelf = nil
        }
        kind = pick(try c.decodeIfPresent(String.self, forKey: .kind))
        clipStartMs = try c.decodeIfPresent(Int.self, forKey: .clipStartMs)
        clipDurationMs = try c.decodeIfPresent(Int.self, forKey: .clipDurationMs)
            .map { min(max($0, 3000), 30000) }
        likeCount = (try c.decodeIfPresent(Int.self, forKey: .likeCount)) ?? 0
        likedByMe = (try c.decodeIfPresent(Bool.self, forKey: .likedByMe)) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(handle, forKey: .handle)
        try c.encode(displayName, forKey: .displayName)
        try c.encode(picture, forKey: .picture)
        try c.encode(text, forKey: .text)
        try c.encode(title, forKey: .title)
        try c.encode(artist, forKey: .artist)
        try c.encode(videoId, forKey: .videoId)
        try c.encode(thumbnail, forKey: .thumbnail)
        try c.encodeIfPresent(isSelf, forKey: .isSelf)
        try c.encode(kind, forKey: .kind)
        try c.encodeIfPresent(clipStartMs, forKey: .clipStartMs)
        try c.encodeIfPresent(clipDurationMs, forKey: .clipDurationMs)
        try c.encode(likeCount, forKey: .likeCount)
        try c.encode(likedByMe, forKey: .likedByMe)
    }
}

/// One like on my song note (GET /social/note-likes), bell feed.
struct NoteLike: Codable, Identifiable {
    var id: String { "\(handle)-\(at ?? 0)" }
    let handle: String
    let displayName: String
    let picture: String
    let at: Double?
    let title: String
    let artist: String
    let videoId: String
    enum CodingKeys: String, CodingKey {
        case handle, picture, at, title, artist
        case displayName = "display_name"
        case videoId = "video_id"
    }
}

struct FriendActivity: Codable {
    let title: String
    let artist: String
    let listener: String
    /// Handle of the listener (never an email); nil on older payloads.
    let handle: String?
    let ts: String?
    /// Embedded track so the row is tappable/playable; nil on older payloads.
    let track: Track?
}

struct FollowSummary: Codable, Hashable {
    let name: String
    /// (FIX 9) The artist's picture: the server sends the artwork of the
    /// artist's most popular catalogue track, "" when it has none. The
    /// Library Artists tab shows the letter circle in that case.
    let image: String
    init(name: String, image: String = "") {
        self.name = name
        self.image = image
    }
    init(from decoder: Decoder) throws {
        if let c = try? decoder.singleValueContainer(), let s = try? c.decode(String.self) {
            name = s
            image = ""
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        image = (try c.decodeIfPresent(String.self, forKey: .image)) ?? ""
    }
    enum CodingKeys: String, CodingKey { case name, image }
}

struct LibraryPayload: Codable {
    let liked: PlaylistSummary?
    let playlists: [PlaylistSummary]
    let shared: [PlaylistSummary]
    let follows: [FollowSummary]

    enum CodingKeys: String, CodingKey { case liked, playlists, shared, follows }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        liked = try c.decodeIfPresent(PlaylistSummary.self, forKey: .liked)
        playlists = (try c.decodeIfPresent([PlaylistSummary].self, forKey: .playlists)) ?? []
        shared = (try c.decodeIfPresent([PlaylistSummary].self, forKey: .shared)) ?? []
        follows = (try? c.decodeIfPresent([FollowSummary].self, forKey: .follows)) ?? (try? c.decodeIfPresent([String].self, forKey: .follows))?.map { FollowSummary(name: $0) } ?? []
    }
}

struct PlaylistPayload: Codable {
    let name: String
    let items: [Track]
    let cover: String?
    let preset: String?
    let collab: Bool
    let collabCode: String?
    let owner: Bool
    let canEdit: Bool

    enum CodingKeys: String, CodingKey {
        case name, items, cover, preset, collab, owner, canEdit
        case collabCode = "collab_code"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? "Playlist"
        items = (try c.decodeIfPresent([Track].self, forKey: .items)) ?? []
        cover = try c.decodeIfPresent(String.self, forKey: .cover)
        preset = try c.decodeIfPresent(String.self, forKey: .preset)
        collab = (try c.decodeIfPresent(Bool.self, forKey: .collab)) ?? false
        collabCode = try c.decodeIfPresent(String.self, forKey: .collabCode)
        owner = (try c.decodeIfPresent(Bool.self, forKey: .owner)) ?? true
        canEdit = (try c.decodeIfPresent(Bool.self, forKey: .canEdit)) ?? true
    }
}

/// A generated taste comparison. Only overlap is sent back, never a full
/// library from either side.
struct TasteMatch: Codable {
    let score: Int?
    let label: String
    let with: String
    let code: String?
    let sameUser: Bool
    let sharedArtists: [String]
    let sharedTracks: [Track]
    let sharedArtistCount: Int
    let sharedTrackCount: Int
    let yourTracks: Int
    let theirTracks: Int
    let yourTop: [String]
    let theirTop: [String]

    enum CodingKeys: String, CodingKey {
        case score, label, with, code
        case sameUser = "same_user"
        case sharedArtists = "shared_artists"
        case sharedTracks = "shared_tracks"
        case sharedArtistCount = "shared_artist_count"
        case sharedTrackCount = "shared_track_count"
        case yourTracks = "your_tracks"
        case theirTracks = "their_tracks"
        case yourTop = "your_top"
        case theirTop = "their_top"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        score = try c.decodeIfPresent(Int.self, forKey: .score)
        label = (try c.decodeIfPresent(String.self, forKey: .label)) ?? "Taste match"
        with = (try c.decodeIfPresent(String.self, forKey: .with)) ?? "A listener"
        code = try c.decodeIfPresent(String.self, forKey: .code)
        sameUser = (try c.decodeIfPresent(Bool.self, forKey: .sameUser)) ?? false
        sharedArtists = (try c.decodeIfPresent([String].self, forKey: .sharedArtists)) ?? []
        sharedTracks = (try c.decodeIfPresent([Track].self, forKey: .sharedTracks)) ?? []
        sharedArtistCount = (try c.decodeIfPresent(Int.self, forKey: .sharedArtistCount)) ?? 0
        sharedTrackCount = (try c.decodeIfPresent(Int.self, forKey: .sharedTrackCount)) ?? 0
        yourTracks = (try c.decodeIfPresent(Int.self, forKey: .yourTracks)) ?? 0
        theirTracks = (try c.decodeIfPresent(Int.self, forKey: .theirTracks)) ?? 0
        yourTop = (try c.decodeIfPresent([String].self, forKey: .yourTop)) ?? []
        theirTop = (try c.decodeIfPresent([String].self, forKey: .theirTop)) ?? []
    }
}

struct TasteLinkPayload: Codable {
    let code: String
    let url: String
}

struct CollabInvite: Codable {
    let code: String
    let url: String
    let name: String?
}

struct CollabPreview: Codable {
    let name: String
    let count: Int
    let curator: String
    let joined: Bool
}

struct ImportService: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let method: String
    let detail: String
    let available: Bool
    let guideUrl: String?

    enum CodingKeys: String, CodingKey {
        case id, name, method, detail, available
        case guideUrl = "guide_url"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? "Service"
        method = (try c.decodeIfPresent(String.self, forKey: .method)) ?? "link"
        detail = (try c.decodeIfPresent(String.self, forKey: .detail)) ?? ""
        available = (try c.decodeIfPresent(Bool.self, forKey: .available)) ?? true
        guideUrl = try c.decodeIfPresent(String.self, forKey: .guideUrl)
    }
}

struct ImportServicesPayload: Codable {
    let services: [ImportService]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        services = (try c.decodeIfPresent([ImportService].self, forKey: .services)) ?? []
    }
}

struct Me: Codable {
    /// Sign-in identity key (email for Google/email accounts). Never
    /// shown as the public name; that is displayName + @handle.
    let username: String
    /// Public username (@handle), user-settable in Settings.
    let handle: String
    let displayName: String
    let onboarded: Bool
    let email: String
    let provider: String
    let picture: String
    /// Seed artists saved by onboarding (POST /auth/onboarding).
    let artists: [String]
    /// Country override for the Home country chart, when the
    /// account has set one (PATCH /account {country}).
    let country: String?

    enum CodingKeys: String, CodingKey {
        case username, handle, onboarded, email, provider, picture, artists, country
        case displayName = "display_name"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawUsername = (try c.decodeIfPresent(String.self, forKey: .username)) ?? ""
        username = rawUsername.isEmpty ? "personal" : rawUsername
        let rawHandle = (try c.decodeIfPresent(String.self, forKey: .handle)) ?? ""
        handle = rawHandle.isEmpty
            ? String(username.split(separator: "@").first ?? "listener")
            : rawHandle
        let rawName = (try c.decodeIfPresent(String.self, forKey: .displayName)) ?? ""
        displayName = rawName.isEmpty ? handle : rawName
        onboarded = (try c.decodeIfPresent(Bool.self, forKey: .onboarded)) ?? true
        email = (try c.decodeIfPresent(String.self, forKey: .email)) ?? ""
        provider = (try c.decodeIfPresent(String.self, forKey: .provider)) ?? ""
        picture = (try c.decodeIfPresent(String.self, forKey: .picture)) ?? ""
        artists = (try c.decodeIfPresent([String].self, forKey: .artists)) ?? []
        country = try c.decodeIfPresent(String.self, forKey: .country)
    }
}

/// One row of GET /explore/artists: the account's most-listened artists
/// (subscriptions + history, charts only as fallback) — the same list the
/// web login wall and the web onboarding grid draw from.
struct ExploreArtist: Codable, Hashable, Identifiable {
    let name: String
    let image: String
    let subscribers: String
    let source: String
    let plays: Int

    var id: String { name.lowercased() }

    init(name: String, image: String, subscribers: String = "", source: String = "", plays: Int = 0) {
        self.name = name
        self.image = image
        self.subscribers = subscribers
        self.source = source
        self.plays = plays
    }

    enum CodingKeys: String, CodingKey { case name, image, subscribers, source, plays }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        image = (try c.decodeIfPresent(String.self, forKey: .image)) ?? ""
        subscribers = (try c.decodeIfPresent(String.self, forKey: .subscribers)) ?? ""
        source = (try c.decodeIfPresent(String.self, forKey: .source)) ?? ""
        plays = (try c.decodeIfPresent(Int.self, forKey: .plays)) ?? 0
    }
}

struct ExploreArtistsPayload: Codable {
    let available: Bool
    let items: [ExploreArtist]

    enum CodingKeys: String, CodingKey { case available, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = (try c.decodeIfPresent(Bool.self, forKey: .available)) ?? true
        items = (try c.decodeIfPresent([ExploreArtist].self, forKey: .items)) ?? []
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

/// A playlist import that runs on the server while the app polls it.
struct ImportJob: Codable {
    let jobId: String?
    let state: String
    let title: String
    let sourceName: String
    let total: Int
    let done: Int
    let imported: Int
    let items: [Track]
    let unmatched: [String]
    let detail: String?
    let playlistId: String?

    enum CodingKeys: String, CodingKey {
        case state, title, total, done, imported, items, unmatched, detail
        case jobId = "job_id"
        case sourceName = "source_name"
        case playlistId = "playlist_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        jobId = try c.decodeIfPresent(String.self, forKey: .jobId)
        state = (try c.decodeIfPresent(String.self, forKey: .state)) ?? "running"
        title = (try c.decodeIfPresent(String.self, forKey: .title)) ?? "Playlist"
        sourceName = (try c.decodeIfPresent(String.self, forKey: .sourceName)) ?? ""
        total = (try c.decodeIfPresent(Int.self, forKey: .total)) ?? 0
        done = (try c.decodeIfPresent(Int.self, forKey: .done)) ?? 0
        imported = (try c.decodeIfPresent(Int.self, forKey: .imported)) ?? 0
        items = (try c.decodeIfPresent([Track].self, forKey: .items)) ?? []
        unmatched = (try c.decodeIfPresent([String].self, forKey: .unmatched)) ?? []
        detail = try c.decodeIfPresent(String.self, forKey: .detail)
        playlistId = try c.decodeIfPresent(String.self, forKey: .playlistId)
    }

    var isRunning: Bool { state == "running" }
    var progress: Double {
        guard total > 0 else { return 0 }
        return min(1, Double(done) / Double(total))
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

/// One public Deezer playlist or album returned by import search. No link and
/// no account on Deezer is needed; the id is enough for the server to read the
/// public track list.
struct DeezerResult: Identifiable, Codable, Hashable {
    let id: String
    let kind: String
    let title: String
    let subtitle: String
    let count: Int
    let art: String?
    let url: String?

    enum CodingKeys: String, CodingKey { case id, kind, title, subtitle, count, art, url }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        kind = (try c.decodeIfPresent(String.self, forKey: .kind)) ?? "playlist"
        title = (try c.decodeIfPresent(String.self, forKey: .title)) ?? "Untitled"
        subtitle = (try c.decodeIfPresent(String.self, forKey: .subtitle)) ?? ""
        count = (try c.decodeIfPresent(Int.self, forKey: .count)) ?? 0
        art = try c.decodeIfPresent(String.self, forKey: .art)
        url = try c.decodeIfPresent(String.self, forKey: .url)
    }
}

struct DeezerSearchPayload: Codable {
    let results: [DeezerResult]

    enum CodingKeys: String, CodingKey { case results }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        results = (try c.decodeIfPresent([DeezerResult].self, forKey: .results)) ?? []
    }
}

// MARK: - Stage 4: Spotify placements

struct SmartList: Codable, Identifiable, Hashable {
    let key: String
    let name: String
    let sub: String?
    let count: Int
    let cover: String?
    var id: String { key }
    enum CodingKeys: String, CodingKey { case key, name, sub, count, cover }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = (try c.decodeIfPresent(String.self, forKey: .key)) ?? ""
        name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? "Smart playlist"
        sub = try c.decodeIfPresent(String.self, forKey: .sub)
        count = (try c.decodeIfPresent(Int.self, forKey: .count)) ?? 0
        cover = try c.decodeIfPresent(String.self, forKey: .cover)
    }
}

struct SmartPayload: Codable {
    let key: String
    let name: String
    let sub: String?
    let count: Int
    let items: [Track]
    let cover: String?
    enum CodingKeys: String, CodingKey { case key, name, sub, count, items, cover }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = (try c.decodeIfPresent(String.self, forKey: .key)) ?? ""
        name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? "Smart playlist"
        sub = try c.decodeIfPresent(String.self, forKey: .sub)
        count = (try c.decodeIfPresent(Int.self, forKey: .count)) ?? 0
        items = (try c.decodeIfPresent([Track].self, forKey: .items)) ?? []
        cover = try c.decodeIfPresent(String.self, forKey: .cover)
    }
}

/// GET /mood/{key}: the model queues songs for one mood. Same item
/// shape as a smart playlist; only name + items are promised.
struct MoodPayload: Codable {
    let name: String
    let items: [Track]
    /// Per-set DJ metadata when the server sends it (DJ Switch
    /// sets); empty on an old server.
    let djSets: [DJSetMeta]
    enum CodingKeys: String, CodingKey { case name, items, djSets = "sets" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? "Mood"
        items = (try c.decodeIfPresent([Track].self, forKey: .items)) ?? []
        djSets = DJMetaDecode.metas(from: decoder)
    }
}

struct WrappedArtist: Codable, Hashable {
    let name: String
    let plays: Int
    let minutes: Int
    let thumbnail: String?
    /// Extra candidate covers (other played tracks by this artist):
    /// one dead/flat thumbnail left Tems/$lux as blank circles.
    let thumbnails: [String]
    enum CodingKeys: String, CodingKey { case name, plays, minutes, thumbnail, thumbnails }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        plays = (try c.decodeIfPresent(Int.self, forKey: .plays)) ?? 0
        minutes = (try c.decodeIfPresent(Int.self, forKey: .minutes)) ?? 0
        thumbnail = try c.decodeIfPresent(String.self, forKey: .thumbnail)
        thumbnails = (try c.decodeIfPresent([String].self, forKey: .thumbnails)) ?? []
    }
}

struct WrappedGenre: Codable, Hashable {
    let family: String
    let label: String
    let plays: Int
    enum CodingKeys: String, CodingKey { case family, label, plays }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        family = (try c.decodeIfPresent(String.self, forKey: .family)) ?? ""
        label = (try c.decodeIfPresent(String.self, forKey: .label)) ?? family
        plays = (try c.decodeIfPresent(Int.self, forKey: .plays)) ?? 0
    }
}

struct BusiestDay: Codable {
    let date: String
    let plays: Int
    enum CodingKeys: String, CodingKey { case date, plays }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = (try c.decodeIfPresent(String.self, forKey: .date)) ?? ""
        plays = (try c.decodeIfPresent(Int.self, forKey: .plays)) ?? 0
    }
}

struct WrappedPayload: Codable {
    let days: Int
    let plays: Int
    let minutes: Int
    let uniqueTracks: Int
    let uniqueArtists: Int
    let topArtists: [WrappedArtist]
    let topTracks: [Track]
    let topGenres: [WrappedGenre]
    let busiestDay: BusiestDay?
    enum CodingKeys: String, CodingKey {
        case days, plays, minutes
        case uniqueTracks = "unique_tracks"
        case uniqueArtists = "unique_artists"
        case topArtists = "top_artists"
        case topTracks = "top_tracks"
        case topGenres = "top_genres"
        case busiestDay = "busiest_day"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        days = (try c.decodeIfPresent(Int.self, forKey: .days)) ?? 0
        plays = (try c.decodeIfPresent(Int.self, forKey: .plays)) ?? 0
        minutes = (try c.decodeIfPresent(Int.self, forKey: .minutes)) ?? 0
        uniqueTracks = (try c.decodeIfPresent(Int.self, forKey: .uniqueTracks)) ?? 0
        uniqueArtists = (try c.decodeIfPresent(Int.self, forKey: .uniqueArtists)) ?? 0
        topArtists = (try c.decodeIfPresent([WrappedArtist].self, forKey: .topArtists)) ?? []
        topTracks = (try c.decodeIfPresent([Track].self, forKey: .topTracks)) ?? []
        topGenres = (try c.decodeIfPresent([WrappedGenre].self, forKey: .topGenres)) ?? []
        busiestDay = try c.decodeIfPresent(BusiestDay.self, forKey: .busiestDay)
    }
}

struct HistoryTrack: Codable {
    let track: Track
    let plays: Int
    enum CodingKeys: String, CodingKey { case track, plays }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        track = try c.decode(Track.self, forKey: .track)
        plays = (try c.decodeIfPresent(Int.self, forKey: .plays)) ?? 1
    }
}

struct HistoryDay: Codable {
    let date: String
    let plays: Int
    let ms: Int
    let tracks: [HistoryTrack]
    let artists: [String]
    enum CodingKeys: String, CodingKey { case date, plays, ms, tracks, artists }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = (try c.decodeIfPresent(String.self, forKey: .date)) ?? ""
        plays = (try c.decodeIfPresent(Int.self, forKey: .plays)) ?? 0
        ms = (try c.decodeIfPresent(Int.self, forKey: .ms)) ?? 0
        tracks = (try c.decodeIfPresent([HistoryTrack].self, forKey: .tracks)) ?? []
        artists = (try c.decodeIfPresent([String].self, forKey: .artists)) ?? []
    }
}

struct FeedStats: Codable {
    var tracks: Int
    var plays: Int
    var artists: Int
    init(tracks: Int = 0, plays: Int = 0, artists: Int = 0) {
        self.tracks = tracks; self.plays = plays; self.artists = artists
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tracks = (try c.decodeIfPresent(Int.self, forKey: .tracks)) ?? 0
        plays = (try c.decodeIfPresent(Int.self, forKey: .plays)) ?? 0
        artists = (try c.decodeIfPresent(Int.self, forKey: .artists)) ?? 0
    }
    enum CodingKeys: String, CodingKey { case tracks, plays, artists }
}

struct FeedStatsPayload: Codable {
    let stats: FeedStats?
    enum CodingKeys: String, CodingKey { case stats }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stats = try c.decodeIfPresent(FeedStats.self, forKey: .stats)
    }
}

struct LastfmStatus: Codable {
    let configured: Bool
    let connected: Bool
    enum CodingKeys: String, CodingKey { case configured, connected }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        configured = (try c.decodeIfPresent(Bool.self, forKey: .configured)) ?? false
        connected = (try c.decodeIfPresent(Bool.self, forKey: .connected)) ?? false
    }
}


// MARK: - Artist discography (the web's `/artist?name=` payload)

/// One album, single or EP on an artist page. Every field but the name is
/// optional because the web treats them that way (`rel.year ? ... : ''`).
struct Release: Identifiable, Hashable, Decodable {
    let name: String
    let type: String
    let year: Int?
    let count: Int?
    let cover: URL?
    let items: [Track]

    var id: String { "\(type)|\(name)|\(year ?? 0)" }
    var isAlbum: Bool { type == "Album" }
    var subtitle: String {
        var parts = [type.isEmpty ? "Album" : type]
        if let year { parts.append(String(year)) }
        if let count { parts.append("\(count)") }
        return parts.joined(separator: " · ")
    }

    /// Build a release from local data (e.g. a Library album grouped
    /// from Liked tracks), where there is no JSON to decode. The custom
    /// Decodable init below suppresses the memberwise init, so this
    /// restores it.
    init(name: String, type: String, year: Int? = nil, count: Int? = nil,
         cover: URL? = nil, items: [Track] = []) {
        self.name = name
        self.type = type
        self.year = year
        self.count = count
        self.cover = cover
        self.items = items
    }

    static func == (a: Release, b: Release) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    private enum Keys: String, CodingKey { case name, type, year, count, cover, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        name = try c.decode(String.self, forKey: .name)
        type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? "Album"
        year = Self.flexibleInt(c, .year)
        count = Self.flexibleInt(c, .count)
        cover = (try? c.decodeIfPresent(String.self, forKey: .cover)).flatMap { $0 }.flatMap(URL.init(string:))
        items = (try? c.decodeIfPresent([Track].self, forKey: .items)) ?? []
    }

    private static func flexibleInt(_ c: KeyedDecodingContainer<Keys>, _ key: Keys) -> Int? {
        if let i = try? c.decodeIfPresent(Int.self, forKey: key) { return i }
        if let s = try? c.decodeIfPresent(String.self, forKey: key) { return Int(s) }
        return nil
    }
}

/// The server's /lyrics payload: timed lines when it has them, plain text
/// when it does not. The plain text lives under "plain", not "lyrics".
struct LyricsPayload: Codable {
    let available: Bool
    let synced: Bool
    let lines: [LyricLine]
    let plain: String?
    let instrumental: Bool?
    let noLyricsReason: String?
    let label: String?
    /// Bundle198 meanings quality (server-optional): when the
    /// meanings model improves, the server can say so and the
    /// panel shows it. Every spelling the server might use is
    /// accepted; absent = today's display, unchanged.
    let meaningsModel: String?
    let meaningsQuality: String?
    let meaningsVersion: String?

    enum CodingKeys: String, CodingKey {
        case available, synced, lines, plain, instrumental, label
        case noLyricsReason = "no_lyrics_reason"
        case meaningsModel = "meanings_model"
        case meaningModel = "meaning_model"
        case model
        case meaningsQuality = "meanings_quality"
        case meaningQuality = "meaning_quality"
        case quality
        case meaningsVersion = "meanings_version"
        case meaningVersion = "meaning_version"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = (try? c.decode(Bool.self, forKey: .available)) ?? false
        synced = (try? c.decode(Bool.self, forKey: .synced)) ?? false
        lines = (try? c.decode([LyricLine].self, forKey: .lines)) ?? []
        plain = try? c.decodeIfPresent(String.self, forKey: .plain)
        instrumental = try? c.decodeIfPresent(Bool.self, forKey: .instrumental)
        noLyricsReason = try? c.decodeIfPresent(String.self, forKey: .noLyricsReason)
        label = try? c.decodeIfPresent(String.self, forKey: .label)
        meaningsModel = (try? c.decodeIfPresent(String.self, forKey: .meaningsModel))
            ?? (try? c.decodeIfPresent(String.self, forKey: .meaningModel))
            ?? (try? c.decodeIfPresent(String.self, forKey: .model)) ?? nil
        meaningsQuality = (try? c.decodeIfPresent(String.self, forKey: .meaningsQuality))
            ?? (try? c.decodeIfPresent(String.self, forKey: .meaningQuality))
            ?? (try? c.decodeIfPresent(String.self, forKey: .quality)) ?? nil
        if let v = try? c.decodeIfPresent(String.self, forKey: .meaningsVersion) {
            meaningsVersion = v
        } else if let v = try? c.decodeIfPresent(Int.self, forKey: .meaningsVersion) {
            meaningsVersion = String(v)
        } else if let v = try? c.decodeIfPresent(String.self, forKey: .meaningVersion) {
            meaningsVersion = v
        } else {
            meaningsVersion = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(available, forKey: .available)
        try c.encode(synced, forKey: .synced)
        try c.encode(lines, forKey: .lines)
        try c.encodeIfPresent(plain, forKey: .plain)
        try c.encodeIfPresent(instrumental, forKey: .instrumental)
        try c.encodeIfPresent(noLyricsReason, forKey: .noLyricsReason)
        try c.encodeIfPresent(label, forKey: .label)
        try c.encodeIfPresent(meaningsModel, forKey: .meaningsModel)
        try c.encodeIfPresent(meaningsQuality, forKey: .meaningsQuality)
        try c.encodeIfPresent(meaningsVersion, forKey: .meaningsVersion)
    }

    /// "Meanings · <model> · <quality>" footer, only when the
    /// server actually reports a model/quality. Never invented.
    var meaningsQualityLine: String? {
        let parts = [meaningsModel, meaningsQuality,
                     meaningsVersion.map { "v\($0)" }]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        return "Meanings · " + parts.joined(separator: " · ")
    }

    struct LyricLine: Codable {
        let startMs: Double
        let text: String
        /// Real per-word timing from enhanced LRC, when the track has
        /// it. Nil for most tracks -- then the panel highlights the
        /// whole line instead of guessing word timing.
        let words: [LyricWord]?
        /// Groq-generated English translation (null when the line is
        /// already English) and one-sentence meaning, when the panel
        /// asked for them. Generated, not authoritative -- the panel
        /// labels them AI-generated.
        let translation: String?
        let meaning: String?
        /// Bundle198 per-line meaning confidence (0...1 or
        /// 0...100), server-optional. Shown as High/Medium/Low
        /// beside the expanded meaning; absent = no chip.
        let meaningConfidence: Double?

        enum CodingKeys: String, CodingKey {
            case startMs, text, words, translation, meaning
            case meaningConfidence = "meaning_confidence"
            case confidence
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            startMs = (try? c.decode(Double.self, forKey: .startMs)) ?? 0
            text = (try? c.decode(String.self, forKey: .text)) ?? ""
            words = try? c.decodeIfPresent([LyricWord].self, forKey: .words)
            translation = try? c.decodeIfPresent(String.self, forKey: .translation)
            meaning = try? c.decodeIfPresent(String.self, forKey: .meaning)
            meaningConfidence = (try? c.decodeIfPresent(Double.self, forKey: .meaningConfidence))
                ?? (try? c.decodeIfPresent(Double.self, forKey: .confidence)) ?? nil
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(startMs, forKey: .startMs)
            try c.encode(text, forKey: .text)
            try c.encodeIfPresent(words, forKey: .words)
            try c.encodeIfPresent(translation, forKey: .translation)
            try c.encodeIfPresent(meaning, forKey: .meaning)
            try c.encodeIfPresent(meaningConfidence, forKey: .meaningConfidence)
        }

        var meaningConfidenceLabel: String? {
            guard let raw = meaningConfidence else { return nil }
            let v = raw > 1 ? raw / 100 : raw
            if v >= 0.8 { return "High confidence" }
            if v >= 0.5 { return "Medium confidence" }
            return "Low confidence"
        }
    }

    struct LyricWord: Codable {
        let text: String
        let startMs: Double
        let endMs: Double
    }
}


/// One artist in the web artist page's "similar artists" row.
struct SimilarArtist: Decodable {
    let name: String
    let thumbnail: String?

    init(name: String, thumbnail: String?) {
        self.name = name.themisArtist
        self.thumbnail = thumbnail
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = ((try c.decodeIfPresent(String.self, forKey: .name)) ?? "").themisArtist
        thumbnail = try c.decodeIfPresent(String.self, forKey: .thumbnail)
    }

    private enum CodingKeys: String, CodingKey { case name, thumbnail }
}

struct ArtistDetail: Decodable {
    let image: URL?
    let releases: [Release]
    /// The artist's whole catalogue, not the search's top slice.
    let tracks: [Track]
    let count: Int
    let bio: String?
    let origin: String?
    let born: String?
    let genres: [String]
    let followerCount: Int
    let monthlyListeners: Int
    let similar: [SimilarArtist]
    /// True on the `artist?fast=1` first paint: tracks/image/counts
    /// are real, releases/bio/similar may still be missing and land
    /// via `artist/extras`. Absent (old payload) means complete.
    let partial: Bool

    private enum Keys: String, CodingKey {
        case image, releases, tracks, count, bio, origin, born, genres, similar, partial
        case followerCount = "follower_count"
        case monthlyListeners = "monthly_listeners"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        image = (try? c.decodeIfPresent(String.self, forKey: .image)).flatMap { $0 }.flatMap(URL.init(string:))
        // One malformed track must not hide the rest of the catalogue.
        var ts: [Track] = []
        if var arr = try? c.nestedUnkeyedContainer(forKey: .tracks) {
            while !arr.isAtEnd {
                if let t = try? arr.decode(Track.self) { ts.append(t) }
                else { _ = try? arr.decode(Skip.self) }
            }
        }
        tracks = ts
        count = (try? c.decodeIfPresent(Int.self, forKey: .count)) ?? ts.count
        bio = try? c.decodeIfPresent(String.self, forKey: .bio)
        origin = try? c.decodeIfPresent(String.self, forKey: .origin)
        born = try? c.decodeIfPresent(String.self, forKey: .born)
        genres = (try? c.decodeIfPresent([String].self, forKey: .genres)) ?? []
        followerCount = (try? c.decodeIfPresent(Int.self, forKey: .followerCount)) ?? 0
        monthlyListeners = (try? c.decodeIfPresent(Int.self, forKey: .monthlyListeners)) ?? 0
        similar = (try? c.decodeIfPresent([SimilarArtist].self, forKey: .similar)) ?? []
        partial = (try? c.decodeIfPresent(Bool.self, forKey: .partial)) ?? false
        // One malformed release must not hide the rest of the discography.
        var list: [Release] = []
        if var arr = try? c.nestedUnkeyedContainer(forKey: .releases) {
            while !arr.isAtEnd {
                if let rel = try? arr.decode(Release.self) { list.append(rel) }
                else { _ = try? arr.decode(Skip.self) }
            }
        }
        releases = list
    }

    private struct Skip: Decodable {}
}

/// One friend bubble on a track from /song/bubbles
/// (kind: like / cosign / now_playing).
struct SongBubble: Codable, Identifiable {
    var id: String { handle + kind }
    let handle: String
    let displayName: String
    let picture: String
    let kind: String
    let text: String
    enum CodingKeys: String, CodingKey {
        case handle, picture, kind, text
        case displayName = "display_name"
    }
}
