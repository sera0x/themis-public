import Foundation

enum APIError: Error, LocalizedError {
    case unauthorized
    case status(Int)
    /// Server detail text + HTTP status (code kept so chat can
    /// tell a permanent 403 gate rejection from a retryable
    /// transport/5xx/429 failure -- build 158).
    case message(String, code: Int)
    case transport(String)
    /// Response arrived but did not decode (build 174). Kept apart
    /// from .transport: a bad payload shape fails identically on
    /// every retry, so it must never be retried. Before this, get()
    /// wrapped DecodingError as .transport (retryable) and
    /// post()/patch() let it escape raw (callers defaulted it to
    /// retryable) -- both retried a decode error that could not land.
    case decoding(String)

    /// True only when tapping retry could ever succeed:
    /// transport, 429, or 5xx. A 403 gate rejection retried
    /// 4 times on Excel's phone (2026-12-21) and could never land.
    var isRetryable: Bool {
        switch self {
        case .transport: return true
        case .status(let code): return code == 429 || code >= 500
        case .message(_, let code): return code == 429 || code >= 500
        case .unauthorized: return false
        case .decoding: return false
        }
    }

    var errorDescription: String? {
        switch self {
        case .unauthorized: return "Not signed in"
        case .status(let code): return "Server returned \(code)"
        case .message(let text, _): return text
        case .transport(let message): return message
        case .decoding(let message): return message
        }
    }
}

struct AuthConfig: Decodable {
    let google: Bool
    let email: Bool
}

struct EmailVerifyResult: Decodable {
    let ok: Bool
    let newAccount: Bool

    enum CodingKeys: String, CodingKey {
        case ok
        case newAccount = "new_account"
    }
}

/// Thin client over the existing FastAPI backend. The recommendation engine,
/// the yt-dlp resolver and the database all stay where they are; this app is
/// a native face on the same JSON API the web player uses.
final class API: @unchecked Sendable {
    static let shared = API()

    /// Bundle 185: playthemis.xyz is the primary API host (live
    /// Dec 26, same server through Cloudflare); the dkit host is
    /// the fallback perform() retries on when the primary cannot
    /// be reached (see perform). Share/download links already
    /// canonicalised on playthemis in bundle 184.
    static let base = URL(string: "https://playthemis.xyz")!
    static let fallbackBase = URL(string: "https://themis.dkit.name.ng")!
    /// Google sign-in stays on the dkit host for now: the OAuth
    /// callback was registered there, and flipping the auth host
    /// before the playthemis callback is proven registered would
    /// break sign-in. Flip only with server-side proof.
    static let authBase = fallbackBase

    private let session: URLSession
    private let backgroundSession: URLSession
    private var loudnessSeen = Set<String>()

    private init() {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = .shared
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 10
        session = URLSession(configuration: config)
        // Background prep (prepare/loudness/events) on its own capped
        // session so a failing queue cannot starve feed/search/home.
        let bg = URLSessionConfiguration.default
        bg.httpCookieStorage = .shared
        bg.httpShouldSetCookies = true
        bg.httpCookieAcceptPolicy = .always
        bg.httpMaximumConnectionsPerHost = 2
        bg.timeoutIntervalForRequest = 20
        bg.requestCachePolicy = .reloadIgnoringLocalCacheData
        backgroundSession = URLSession(configuration: bg)
    }

    // MARK: - Session

    /// The signed session token. AVPlayer has no cookie jar of its own, so the
    /// media URL carries the same token the web build keeps in a cookie.
    nonisolated static func sessionToken() -> String? {
        let cookies = HTTPCookieStorage.shared.cookies ?? []
        // The server quotes the cookie when the token's base64 payload
        // ends with "=" padding, and iOS keeps the quotes -- a quoted
        // token 401s /audio. Strip them here (the server also strips
        // them now, but a clean token is the right thing to send).
        return cookies.first { $0.name == "themis_session" && !$0.value.isEmpty }?
            .value.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }

    nonisolated static func clearSession() {
        for cookie in HTTPCookieStorage.shared.cookies ?? [] where cookie.name == "themis_session" {
            HTTPCookieStorage.shared.deleteCookie(cookie)
        }
    }

    // MARK: - URLs

    /// Upgrade a YouTube thumbnail URL to the highest resolution.
    /// Genre covers come back as mqdefault (320x180); maxres is 1280x720.
    /// Returns the original URL unchanged when it is not a YouTube thumb.
    static func hiResThumb(_ urlString: String?) -> URL? {
        guard let urlString else { return nil }
        let hi = urlString
            .replacingOccurrences(of: "mqdefault.jpg", with: "maxresdefault.jpg")
            .replacingOccurrences(of: "hqdefault.jpg", with: "maxresdefault.jpg")
        return URL(string: hi)
    }

    nonisolated static func artURL(videoId rawId: String, size: Int) -> URL? {
        // Cached/imported rows may carry yt:/ytm: prefixed ids; prefixed
        // thumbnail URLs 404 and covers render blank.
        var videoId = rawId
        for pre in ["ytm:", "yt:"] where videoId.hasPrefix(pre) {
            videoId = String(videoId.dropFirst(pre.count)); break
        }
        // Server /artwork returns a square, bar-trimmed cover (original
        // album art centre, no letterbox/Vevo frame). Raw ytimg frames
        // are 16:9 with baked bars -- never use them as covers.
        var c = URLComponents(url: base.appendingPathComponent("artwork"), resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "video_id", value: videoId),
                         URLQueryItem(name: "size", value: String(max(64, min(size, 1280))))]
        return c?.url
    }

    /// What AVPlayer should load. `kind=m4a` because AVFoundation decodes AAC
    /// but not Opus-in-WebM, and yt-dlp's Opus rendition is the default for a
    /// browser user agent.
    nonisolated static func audioURL(videoId: String, quality: String = "high") -> URL? {
        var components = URLComponents(url: base.appendingPathComponent("audio"),
                                       resolvingAgainstBaseURL: false)
        var items = [
            URLQueryItem(name: "video_id", value: videoId),
            URLQueryItem(name: "kind", value: "m4a"),
            URLQueryItem(name: "quality", value: quality),
            // No direct=1: the phone gets the Google address fine but its
            // AVPlayer never plays from it (carrier path to googlevideo
            // stalls), so the song sits at 0:00. The VPS proxy returns
            // real audio bytes and is the reliable path for this phone.
        ]
        if let token = sessionToken() {
            items.append(URLQueryItem(name: "t", value: token))
        }
        components?.queryItems = items
        return components?.url
    }

    /// A square crop of any allowed artwork source. Used for Apple's animated
    /// cover poster, which is far sharper than a video thumbnail.
    nonisolated static func artURL(src: String, size: Int) -> URL? {
        var components = URLComponents(url: base.appendingPathComponent("artwork"),
                                       resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "src", value: src),
            URLQueryItem(name: "size", value: String(max(64, min(size, 1280)))),
        ]
        return components?.url
    }

    nonisolated static func motionArtURL(artist: String, album: String, title: String = "") -> URL? {
        var components = URLComponents(url: base.appendingPathComponent("motion-art"),
                                       resolvingAgainstBaseURL: false)
        var items = [
            URLQueryItem(name: "artist", value: artist),
            URLQueryItem(name: "album", value: album),
        ]
        // The server resolves the album from the title when the track
        // has none (downloads, radio rows, null-album DB rows), so the
        // track's real animated cover is found either way.
        if !title.isEmpty {
            items.append(URLQueryItem(name: "title", value: title))
        }
        components?.queryItems = items
        return components?.url
    }

    /// What sign-in methods this server actually offers.
    func authConfig() async throws -> AuthConfig {
        try await get("auth/config")
    }

    /// The URL to open for Google sign-in. `native=1` makes the callback return
    /// to `themis://auth?t=…` instead of setting a browser-only cookie.
    nonisolated static func googleAuthURL() -> URL? {
        var components = URLComponents(url: authBase.appendingPathComponent("auth/google"),
                                       resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "native", value: "1")]
        return components?.url
    }

    /// Pop a session that arrived as a URL token (Google sign-in) into the
    /// shared cookie jar, so every later request and AVPlayer see it.
    static func adoptSession(token: String) {
        // Bundle 185 session migration: plant the SAME token
        // under BOTH hosts. The token itself is host-independent
        // (server-signed; perform() also attaches it manually),
        // so an existing dkit-era login keeps working on
        // playthemis with no re-login, and a fallback retry to
        // dkit carries it too. Session.restore() already calls
        // this on every launch with the stored token.
        for host in [base.host, fallbackBase.host].compactMap({ $0 }) {
            let props: [HTTPCookiePropertyKey: Any] = [
                .name: "themis_session",
                .value: token,
                .domain: host,
                .path: "/",
                .secure: "TRUE",
                .expires: Date().addingTimeInterval(60 * 60 * 24 * 30),
            ]
            if let cookie = HTTPCookie(properties: props) {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
        }
    }

    // MARK: - Calls

    func login(username: String, password: String) async throws {
        let _: EmptyReply = try await post("auth/password", body: ["username": username, "password": password])
        try requireSession()
    }

    func startEmailCode(email: String, purpose: String = "login") async throws {
        let _: EmptyReply = try await post("auth/email/start", body: ["email": email, "purpose": purpose])
    }

    func verifyEmailCode(email: String, code: String,
                         purpose: String = "login", name: String? = nil,
                         password: String? = nil) async throws -> EmailVerifyResult {
        var body: [String: Any] = ["email": email, "code": code, "purpose": purpose]
        if let name, !name.isEmpty { body["name"] = name }
        if let password, !password.isEmpty { body["password"] = password }
        let result: EmailVerifyResult = try await post("auth/email/verify", body: body)
        try requireSession()
        return result
    }

    private func requireSession() throws {
        // The cookie arrives on the sign-in response; URLSession only keeps it
        // when the server offers a path/expiry, so verify it landed.
        if Self.sessionToken() == nil {
            throw APIError.transport("Signed in, but the session was not saved. Try again.")
        }
    }

    /// Rename the account. Returns the stored name (server trims and caps it).
    func updateDisplayName(_ name: String) async throws -> String {
        struct Reply: Decodable { let display_name: String }
        let reply: Reply = try await patch("account", body: ["display_name": name])
        return reply.display_name
    }

    /// Set the public username (@handle). Server validates format and
    /// uniqueness; its detail message (taken/invalid) surfaces as-is.
    func updateHandle(_ handle: String) async throws -> String {
        struct Reply: Decodable { let handle: String }
        let reply: Reply = try await patch("account", body: ["handle": handle])
        return reply.handle
    }

    /// Country override for the Home country chart. PATCH /account
    /// {country: "NG"}; returns the stored code when the server
    /// echoes one. The reply shape is not pinned down, so every
    /// field is optional -- a 2xx with any body is success.
    func updateCountry(_ code: String) async throws -> String? {
        struct Reply: Decodable { let country: String? }
        let reply: Reply = try await patch("account", body: ["country": code])
        return reply.country
    }

    /// Playlists already in the linked YouTube Music account.
    func ytmusicPlaylists() async throws -> YtPlaylistPayload {
        try await get("ytmusic/library/playlists", query: [
            URLQueryItem(name: "limit", value: "50"),
        ])
    }

    /// Pull one of those playlists into the local library; no link needed.
    func importYtPlaylist(id: String) async throws -> YtImportPayload {
        try await post("ytmusic/playlist/import", body: ["url": id])
    }

    /// Import a playlist from a pasted Spotify / Apple Music / Deezer / YouTube
    /// Music link. The server reads the link and matches each song, then the
    /// app polls `importStatus` for progress.
    func importLink(url: String) async throws -> ImportJob {
        try await post("import/link", body: ["url": url])
    }

    func importStatus(jobId: String) async throws -> ImportJob {
        try await get("import/link/\(jobId)")
    }

    /// Find public Deezer playlists or albums by name. Importing is a search
    /// and a tap; there is no link to hunt down and no account to link.
    func deezerSearch(_ text: String, kind: String) async throws -> [DeezerResult] {
        let payload: DeezerSearchPayload = try await get("import/deezer/search", query: [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "kind", value: kind),
        ])
        return payload.results
    }

    /// Start importing one Deezer result picked from that search.
    func importDeezer(kind: String, id: String, name: String?) async throws -> ImportJob {
        var body: [String: Any] = ["kind": kind, "id": id]
        if let name, !name.isEmpty { body["name"] = name }
        return try await post("import/deezer", body: body)
    }

    /// Which services can transfer music in, and how each one is authorized.
    func importServices() async throws -> [ImportService] {
        let payload: ImportServicesPayload = try await get("import/services")
        return payload.services
    }

    // MARK: - Taste match, collaboration, generated playlists

    /// The listener's reusable share code for comparing taste with a friend.
    func tasteLink() async throws -> TasteLinkPayload {
        try await post("taste/link", body: [:])
    }

    func tasteMatch(code: String) async throws -> TasteMatch {
        try await get("taste/\(code)")
    }

    /// Turn sharing on for a playlist and get its invite code.
    func collabInvite(playlistId: String) async throws -> CollabInvite {
        try await post("playlists/\(playlistId)/collab", body: [:])
    }

    func collabPreview(code: String) async throws -> CollabPreview {
        try await get("collab/\(code)")
    }

    func joinCollab(code: String) async throws -> PlaylistSummary {
        try await post("collab/join", body: ["code": code])
    }

    // MARK: - Circle (bundle 178) + Blend (bundle 178)
    //
    // Circle routes per SPEC section 2 (Redis room state,
    // SSE for guests -- the SSE client itself lives in
    // CircleView.swift because it streams). Blend routes per
    // IMPLEMENTATION.md. Track payloads ride as minimal dicts
    // so the server can echo a playable row to guests without
    // a catalogue lookup for songs it has never seen.

    private func circleTrackBody(_ track: Track) -> [String: Any] {
        var body: [String: Any] = [
            "id": track.id,
            "video_id": track.videoId ?? "",
            "title": track.title,
            "artist": track.artist,
        ]
        if let album = track.album, !album.isEmpty { body["album"] = album }
        if let ms = track.durationMs { body["duration_ms"] = ms }
        if let thumb = track.thumbnail, !thumb.isEmpty {
            body["thumbnail"] = thumb
        }
        return body
    }

    func circleCreate() async throws -> CircleRoom {
        try await post("circle/create", body: [:])
    }

    func circleJoin(code: String) async throws -> CircleRoom {
        try await post("circle/join", body: ["code": code])
    }

    func circleLeave(code: String) async throws {
        let _: EmptyReply = try await post("circle/leave", body: ["code": code])
    }

    /// Host-only state post. The server stamps started_at_ms
    /// on receipt; guests extrapolate from position_ms.
    func circlePostState(code: String, track: Track?, queue: [Track],
                         queueIndex: Int, positionMs: Int,
                         playing: Bool) async throws {
        var body: [String: Any] = [
            "code": code,
            "queue": queue.prefix(50).map { circleTrackBody($0) },
            "queue_index": queueIndex,
            "position_ms": positionMs,
            "playing": playing,
        ]
        if let track { body["track"] = circleTrackBody(track) }
        let _: EmptyReply = try await post("circle/state", body: body)
    }

    func circleSuggest(code: String, track: Track) async throws {
        let _: EmptyReply = try await post(
            "circle/suggest",
            body: ["code": code, "track": circleTrackBody(track)])
    }

    func circleApprove(code: String, suggestionId: String,
                       approve: Bool) async throws -> CircleRoom {
        try await post("circle/approve", body: [
            "code": code, "suggestion_id": suggestionId, "approve": approve,
        ])
    }

    func blendInvite() async throws -> CollabInvite {
        try await post("blend/invite", body: [:])
    }

    func blendAccept(code: String) async throws -> BlendSummary {
        try await post("blend/accept", body: ["code": code])
    }

    func blends() async throws -> BlendListPayload {
        try await get("blend/list")
    }

    func blend(id: String) async throws -> BlendDetail {
        try await get("blend/\(id)")
    }

    func blendLeave(id: String) async throws {
        let _: EmptyReply = try await post("blend/\(id)/leave", body: [:])
    }

    /// Ask the server to build a playlist from one artist's catalogue.
    func playlistFromArtist(_ artist: String, name: String? = nil) async throws -> PlaylistSummary {
        var body: [String: Any] = ["artist": artist, "limit": 20]
        if let name, !name.isEmpty { body["name"] = name }
        return try await post("playlists/from-artist", body: body, timeout: 20)
    }

    func setCoverPreset(playlistId: String, preset: String) async throws -> PlaylistSummary {
        try await post("playlists/\(playlistId)/cover", body: ["preset": preset])
    }

    func uploadCover(playlistId: String, image: Data) async throws -> PlaylistSummary {
        let encoded = image.base64EncodedString()
        return try await post("playlists/\(playlistId)/cover", body: ["image": encoded])
    }

    /// Upload a profile picture. Returns {"picture": "/avatar/<user>.jpg?v=..."}.
    func uploadAvatar(image: Data) async throws -> [String: String] {
        let encoded = image.base64EncodedString()
        return try await post("profile/avatar", body: ["image": encoded])
    }

    func clearCover(playlistId: String) async throws -> PlaylistSummary {
        try await post("playlists/\(playlistId)/cover", body: [String: Any]())
    }

    /// Resolve the server's relative cover path (and leave presets/remote
    /// thumbnails alone).
    nonisolated static func mediaURL(_ path: String?) -> URL? {
        guard let path, !path.isEmpty, !path.hasPrefix("preset:") else { return nil }
        if path.hasPrefix("http://") || path.hasPrefix("https://") {
            // Server rows minted before bundle 185 carry absolute
            // dkit URLs; present them on the primary host (same
            // server, ImageStore falls back if it cannot load).
            return URL(string: path.replacingOccurrences(
                of: "https://themis.dkit.name.ng",
                with: "https://playthemis.xyz"))
        }
        return URL(string: path, relativeTo: base)?.absoluteURL
    }

    // MARK: - Likes and playlists

    struct LikesPayload: Decodable {
        let items: [Track]
    }

    /// The video ids currently in Liked Songs.
    func likedVideoIds() async throws -> Set<String> {
        let payload: LikesPayload = try await get("likes")
        return Set(payload.items.compactMap { $0.videoId })
    }

    /// The full liked tracks (title, artist, videoId). The heart is
    /// per SONG, not per upload: a duplicate row of a liked song must
    /// show liked too, so the caller needs the titles and artists,
    /// not just the video ids.
    func likedTracks() async throws -> [Track] {
        let payload: LikesPayload = try await get("likes")
        return payload.items
    }

    /// One track's current metadata (FIX 7). The player re-reads it when
    /// a track starts, so a length the server has corrected beats the
    /// copy cached on the device instead of being capped by it.
    func track(id: String) async throws -> Track {
        try await get("tracks/\(id)")
    }

    /// The heart: adds when absent, removes when present. Returns the new state.
    func toggleLike(_ track: Track) async throws -> Bool {
        // The server answers {"liked": true|false, "count": …}.
        struct Reply: Decodable { let liked: Bool? }
        var body: [String: Any] = ["video_id": track.videoId ?? ""]
        body["title"] = track.title
        body["artist"] = track.artist
        if let album = track.album, !album.isEmpty { body["album"] = album }
        if let ms = track.durationMs { body["duration_ms"] = ms }
        let reply: Reply = try await post("likes", body: body)
        return reply.liked ?? true
    }

    /// Like (or unlike) a whole album / playlist in one request.
    func setLiked(_ tracks: [Track], liked: Bool) async throws {
        struct Reply: Decodable { let liked: Bool? }
        let items: [[String: Any]] = tracks.compactMap { t in
            guard let vid = t.videoId, !vid.isEmpty else { return nil }
            var item: [String: Any] = ["video_id": vid, "title": t.title, "artist": t.artist]
            if let album = t.album, !album.isEmpty { item["album"] = album }
            if let ms = t.durationMs { item["duration_ms"] = ms }
            return item
        }
        let _: Reply = try await post("likes/batch", body: ["tracks": items, "like": liked])
    }

    func createPlaylist(name: String) async throws -> PlaylistSummary {
        try await post("playlists", body: ["name": name])
    }

    /// Save a genre as a playlist (POST /genre/playlist). Creates or
    /// refreshes the user's kind="genre" playlist with 30 fresh station
    /// tracks; the server re-pulls it daily so new songs arrive.
    func genrePlaylist(genre: String) async throws -> PlaylistSummary {
        try await post("genre/playlist", body: ["genre": genre])
    }

    func addToPlaylist(id: String, track: Track) async throws {
        var body: [String: Any] = ["video_id": track.videoId ?? ""]
        body["title"] = track.title
        body["artist"] = track.artist
        if let album = track.album, !album.isEmpty { body["album"] = album }
        if let ms = track.durationMs { body["duration_ms"] = ms }
        let _: [String: AnyDecodable] = try await post("playlists/\(id)/tracks", body: body)
    }

    func logout() {
        Self.clearSession()
    }

    func me() async throws -> Me {
        try await get("me")
    }

    /// A genre's own page: the server's /genre/station returns the
    /// genre's most-played tracks plus YouTube Music's genre results.
    /// Tapping a genre card opens this station instead of a text search
    /// for the genre word (which matched any song with the word in it).
    func genreStation(genre: String, limit: Int = 30) async throws -> [Track] {
        struct Response: Decodable {
            let available: Bool
            let items: [Track]?
        }
        let payload: Response = try await get("genre/station", query: [
            URLQueryItem(name: "genre", value: genre),
            URLQueryItem(name: "limit", value: String(limit)),
        ])
        return payload.items ?? []
    }

    func genres() async throws -> [GenreBrowseItem] {
        // The web's search empty state is a genre grid from GET /genres:
        // each item is a family with its track count and a cover.
        let payload: GenreBrowsePayload = try await get("genres")
        return payload.items ?? []
    }

    func home(userId: String) async throws -> [Shelf] {
        let payload: HomePayload = try await get("personal/home", query: [
            URLQueryItem(name: "user_id", value: userId),
            URLQueryItem(name: "k", value: "20"),
        ])
        return payload.shelves.filter { !$0.items.isEmpty || !($0.artists ?? []).isEmpty }
    }

    /// Endless Home: the next page of "More from <artist>" shelves from
    /// GET /personal/home/more. `offset` counts seeds (followed artists,
    /// then artists of liked songs), not shelves; each page serves seeds
    /// [offset, offset+k). `hasMore` says whether another page exists.
    func homeMore(userId: String, offset: Int, k: Int = 3) async throws -> HomeMorePayload {
        try await get("personal/home/more", query: [
            URLQueryItem(name: "user_id", value: userId),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "k", value: String(k)),
        ])
    }

    // MARK: - Stage 4: Spotify placements

    func smart() async throws -> [SmartList] {
        struct Response: Decodable { let lists: [SmartList] }
        let response: Response = try await get("smart")
        return response.lists
    }

    func smartPlaylist(key: String) async throws -> SmartPayload {
        try await get("smart/\(key)")
    }

    /// GET /mood/{key}: a queue the model built for one mood
    /// (slow-morning, locked-in, night-drive, heartbreak, gym-mode,
    /// afrobeats-heat). Items carry the smart-playlist track shape.
    func mood(key: String) async throws -> MoodPayload {
        try await get("mood/\(key)")
    }

    /// POST /follows/toggle, the web artist page's Follow button. Returns
    /// whether the artist is followed now.
    func toggleFollow(name: String) async throws -> Bool {
        struct Reply: Decodable { let following: Bool }
        var request = URLRequest(url: Self.base.appendingPathComponent("follows/toggle"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["name": name.themisPrimaryArtist])
        let (data, response) = try await perform(request)
        try Self.validate(data: data, response: response)
        do {
            return try JSONDecoder().decode(Reply.self, from: data).following
        } catch {
            throw APIError.decoding("Bad payload from follows/toggle: \(error.localizedDescription)")
        }
    }

    func follows() async throws -> [FollowSummary] {
        struct Response: Decodable { let follows: [FollowSummary] }
        let response: Response = try await get("follows")
        return response.follows
    }

    /// The onboarding grid: the account's most-listened artists, from
    /// GET /explore/artists — the same endpoint the web login wall and the
    /// web onboarding grid use (subscriptions + history, charts as fallback).
    func exploreArtists(limit: Int = 30, country: String? = nil) async throws -> [ExploreArtist] {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let country, !country.isEmpty {
            query.append(URLQueryItem(name: "country", value: country))
        }
        let payload: ExploreArtistsPayload = try await get("explore/artists", query: query)
        return payload.items.filter { !$0.name.isEmpty }
    }

    /// POST /auth/onboarding: the picked seed artists. The server marks the
    /// account onboarded, stores the names, and follows each artist.
    func submitOnboarding(artists: [String], country: String? = nil,
                          skip: Bool = false) async throws {
        struct Reply: Decodable { let ok: Bool? }
        var body: [String: Any] = ["artists": artists, "skip": skip]
        if let country, !country.isEmpty { body["country"] = country }
        let _: Reply = try await post("auth/onboarding", body: body)
    }

    func chatMessages() async throws -> [ChatMessage] {
        struct Response: Decodable { let items: [ChatMessage] }
        // k=200 (server max): the default 50 mixes every thread, so a
        // busy inbox silently dropped this thread's newest messages.
        let r: Response = try await get("chat/messages",
            query: [URLQueryItem(name: "k", value: "200")], timeout: 10)
        return r.items
    }
    /// Directed when `to` is a handle: reveals the recipient's inbox,
    /// never the sender's. No local gate change on send.
    /// Returns the server's stored message so the optimistic bubble
    /// can swap to server truth without a full reload.
    @discardableResult
    func sendChat(_ text: String, to: String? = nil,
                  reply: ChatMessage? = nil) async throws -> ChatMessage? {
        var body: [String: Any] = ["text": text]
        if let to, !to.isEmpty { body["to"] = to }
        // Reply quote: extra keys a server that does not know them
        // yet may reject — the caller retries without on failure.
        if let reply {
            body["reply_to"] = reply.ts
            body["reply_from"] = reply.from
            body["reply_text"] = reply.previewText
        }
        struct Reply: Decodable { let message: ChatMessage? }
        let r: Reply = try await post("chat/messages", body: body)
        return r.message
    }
    /// Share a song into a chat thread: the message carries the
    /// song card (cover/title/artist) plus an optional note as its
    /// text. The card renders with like + double-tap-to-like on
    /// both platforms; single tap plays.
    @discardableResult
    func sendChatSong(_ track: Track, to: String,
                      note: String = "") async throws -> ChatMessage? {
        struct Reply: Decodable { let message: ChatMessage? }
        let r: Reply = try await post("chat/messages", body: [
            "text": note, "to": to, "song": trackBody(track)])
        return r.message
    }
    /// GET /social/unread {unread, by_sender, latest}: badge counts.
    func unread() async throws -> UnreadState { try await get("social/unread") }
    /// POST /social/read: mark all incoming messages read.
    func markRead() async throws {
        let _: EmptyReply = try await post("social/read", body: [:])
    }
    /// POST /social/push-token: APNs/FCM device token for the day a
    /// paid team / Firebase project exists. Server has no such route
    /// yet -- failure is swallowed by design, never user-visible.
    func registerPushToken(_ token: String, platform: String) async {
        let _: EmptyReply? = try? await post("social/push-token",
            body: ["token": token, "platform": platform])
    }
    func privacy() async throws -> PrivacyState { try await get("social/privacy") }
    func setPrivacy(_ body: [String: Any]) async throws {
        let _: PrivacyState = try await post("social/privacy", body: body)
    }
    /// POST /social/report {handle, message_id?, reason, block?}:
    /// report a listener (optionally one message, optionally also
    /// block in the same call). Throws so the UI toasts honestly.
    func report(handle: String, messageId: String?,
                reason: String, block: Bool) async throws {
        var body: [String: Any] = ["handle": handle,
                                   "reason": reason, "block": block]
        if let messageId, !messageId.isEmpty {
            body["message_id"] = messageId
        }
        let _: EmptyReply = try await post("social/report", body: body)
    }
    func block(user: String, unblock: Bool) async throws -> [String] {
        struct Reply: Decodable { let blocked: [String] }
        let r: Reply = try await post("social/block", body: ["handle": user, "unblock": unblock])
        return r.blocked
    }
    func socialMe() async throws -> SocialProfile { try await get("social/me") }
    func socialUser(_ handle: String) async throws -> SocialProfile { try await get("social/users/\(handle)") }
    func follow(_ handle: String, unfollow: Bool = false) async throws -> String {
        struct Reply: Decodable { let state: String }
        let r: Reply = try await post("social/follow", body: ["handle": handle, "unfollow": unfollow])
        // Following someone new reveals the inbox; unfollow never
        // un-reveals. A mere request to a private account does not.
        if !unfollow, r.state == "following" { await SocialGate.shared.noteFollowed() }
        return r.state
    }
    func songBubbles(videoId: String) async throws -> [SongBubble] {
        struct Response: Decodable { let bubbles: [SongBubble] }
        let r: Response = try await get("song/bubbles",
            query: [URLQueryItem(name: "video_id", value: videoId)])
        return r.bubbles
    }
    func friendNotes() async throws -> [FriendNote] {
        // Set notes under items, live notes under live when the
        // server splits them; either may be absent. Lossy per item:
        // one malformed note must never sink the whole tray.
        struct LossyNotes: Decodable {
            let notes: [FriendNote]
            private struct Failable: Decodable {
                let note: FriendNote?
                init(from decoder: Decoder) throws {
                    note = try? FriendNote(from: decoder)
                }
            }
            init(from decoder: Decoder) throws {
                notes = try [Failable](from: decoder).compactMap(\.note)
            }
        }
        struct Response: Decodable {
            let items: LossyNotes?
            let live: LossyNotes?
            enum CodingKeys: String, CodingKey { case items, live }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                items = (try? c.decodeIfPresent(LossyNotes.self, forKey: .items)) ?? nil
                live = (try? c.decodeIfPresent(LossyNotes.self, forKey: .live)) ?? nil
            }
        }
        let r: Response = try await get("social/notes")
        return (r.items?.notes ?? []) + (r.live?.notes ?? [])
    }
    func setNote(text: String, track: Track?,
                 clipStartMs: Int? = nil, clipDurationMs: Int? = nil) async throws {
        var body: [String: Any] = ["text": text, "title": track?.title ?? "",
            "artist": track?.artist ?? "", "video_id": track?.videoId ?? ""]
        if let clipStartMs { body["clip_start_ms"] = max(0, clipStartMs) }
        if let clipDurationMs {
            body["clip_duration_ms"] = min(max(clipDurationMs, 3000), 30000)
        }
        let _: EmptyReply = try await post("social/notes", body: body)
    }

    /// Like/unlike a friend's song NOTE (not the song). Server
    /// notifies the owner (bell feed + best-effort push).
    func likeNote(handle: String, like: Bool) async throws -> (liked: Bool, count: Int) {
        struct Reply: Decodable { let liked: Bool; let likeCount: Int
            enum CodingKeys: String, CodingKey {
                case liked; case likeCount = "like_count" } }
        let r: Reply = try await post("social/notes/like",
                                      body: ["handle": handle, "like": like])
        return (r.liked, r.likeCount)
    }

    func noteLikes() async throws -> [NoteLike] {
        struct Reply: Decodable { let items: [NoteLike] }
        return (try await get("social/note-likes") as Reply).items
    }

    func clearNote() async throws {
        let _: EmptyReply = try await post("social/notes", body: ["clear": true])
    }
    func friendActivity() async throws -> [FriendActivity] {
        struct Response: Decodable { let items: [FriendActivity] }
        let response: Response = try await get("friends/activity")
        return response.items
    }

    private func trackBody(_ t: Track) -> [String: Any] {
        ["video_id": t.videoId ?? "", "title": t.title, "artist": t.artist,
         "album": t.album ?? "", "duration_ms": t.durationMs ?? 0,
         "thumbnail": t.thumbnail ?? "", "thumbnail_hd": t.thumbnailHD ?? ""]
    }
    func cosign(_ track: Track, reason: String = "on repeat") async throws {
        struct R: Decodable { let ok: Bool }
        let _: R = try await post("social/cosign", body: ["track": trackBody(track), "reason": reason])
        // Co-sign alone never reveals the inbox.
    }
    func cosigns() async throws -> [CoSignItem] {
        struct R: Decodable { let items: LossyList<CoSignItem> }
        return (try await get("social/cosigns") as R).items.items
    }
    func peopleSearch(_ q: String) async throws -> [PersonHit] {
        struct R: Decodable { let items: [PersonHit] }
        return (try await get("social/people", query: [URLQueryItem(name: "q", value: q)]) as R).items
    }
    func sendRec(to: String, track: Track, note: String) async throws {
        struct R: Decodable { let ok: Bool }
        let _: R = try await post("social/recs", body: ["to": to, "track": trackBody(track), "note": note])
        // A rec alone never reveals the inbox.
    }
    func recs() async throws -> (inbox: [RecItem], sent: [RecItem]) {
        struct R: Decodable { let inbox: LossyList<RecItem>; let sent: LossyList<RecItem> }
        let r: R = try await get("social/recs")
        return (r.inbox.items, r.sent.items)
    }
    func recState(id: String, state: String) async {
        struct R: Decodable { let ok: Bool }
        let _: R? = try? await post("social/recs/\(id)/state", body: ["state": state])
    }
    func followedBy(artist: String) async -> String {
        struct R: Decodable { let text: String }
        let r: R? = try? await get("social/followed-by", query: [URLQueryItem(name: "artist", value: artist)])
        return r?.text ?? ""
    }

    func songSocial(videoId: String) async throws -> SongSocial {
        try await get("song/social", query: [URLQueryItem(name: "video_id", value: videoId)])
    }
    func makeBlend(code: String) async throws -> PlaylistSummary {
        try await post("taste/" + code + "/blend", body: [:])
    }

    func tasteReading() async throws -> TastePayload { try await get("taste") }
    func wrapped(days: Int = 365) async throws -> WrappedPayload {
        try await get("wrapped", query: [URLQueryItem(name: "days", value: String(days))])
    }

    func history() async throws -> [HistoryDay] {
        struct Response: Decodable { let days: [HistoryDay] }
        let response: Response = try await get("history")
        return response.days
    }

    func homeStats() async throws -> FeedStats {
        let response: FeedStatsPayload = try await get("feed", query: [
            URLQueryItem(name: "section", value: "home"),
            URLQueryItem(name: "k", value: "1"),
        ])
        return response.stats ?? FeedStats()
    }

    func resetRecommendations() async throws {
        let _: EmptyReply = try await post("algorithm/reset", body: [:])
    }

    func lastfmStatus() async throws -> LastfmStatus {
        try await get("lastfm/status")
    }

    func importSpotifyHistory(entries: [[String: Any]]) async throws {
        guard let data = try? JSONSerialization.data(withJSONObject: entries) else { return }
        var request = URLRequest(url: Self.base.appendingPathComponent("import/spotify"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        _ = try await perform(request)
    }

    func feed(userId: String, section: String, k: Int = 30,
              timeout: TimeInterval? = nil) async throws -> [Track] {
        let payload = try await feedPayload(userId: userId, section: section, k: k,
                                            timeout: timeout)
        return payload.items.filter { $0.isPlayable }
    }

    /// GET /dj/feed?sets=4&talk=normal|less|off: three-pool
    /// mini-sets (familiar/forgotten/new, 24h block). Response:
    /// sets[].{n,items,counts,diagnostic,commentary,speak},
    /// flat items with dj_pool/dj_set, diagnostics[].
    func djFeed(talk: String) async throws -> FeedPayload {
        try await get("dj/feed", query: [
            URLQueryItem(name: "sets", value: "4"),
            URLQueryItem(name: "talk", value: talk),
        ], timeout: 30)
    }

    /// Same feed, whole payload: DJ entry fallback when
    /// /dj/feed is unavailable (old server / empty pools).
    func feedPayload(userId: String, section: String, k: Int = 30,
                     timeout: TimeInterval? = nil) async throws -> FeedPayload {
        try await get("feed", query: [
            URLQueryItem(name: "user_id", value: userId),
            URLQueryItem(name: "section", value: section),
            URLQueryItem(name: "k", value: String(k)),
        ], timeout: timeout)
    }

    /// GET /trending?limit=20: the fallback THEMIS chart (Home row
    /// + Discover badge) when /charts/home is not up. Rank order is
    /// the server's; items without a video id can never play from
    /// this payload (it carries no search_query), so they never show.
    func trending(limit: Int = 20) async throws -> [TrendingItem] {
        let payload: TrendingPayload = try await get("trending", query: [
            URLQueryItem(name: "limit", value: String(limit)),
        ])
        return Self.cleanedChart(payload.items, playableOnly: true)
    }

    /// GET /charts/home?limit=20: the three Home chart rows --
    /// THEMIS, global, and the account's country. Global/country
    /// entries may have no video_id; they stay, and a tap resolves
    /// them by search (search_query, else "artist title").
    func chartsHome(limit: Int = 20) async throws -> ChartsHome {
        let payload: ChartsHomePayload = try await get("charts/home", query: [
            URLQueryItem(name: "limit", value: String(limit)),
        ])
        return ChartsHome(
            themis: Self.cleanedChart(payload.themis?.items ?? [], playableOnly: false),
            global: Self.cleanedChart(payload.global?.items ?? [], playableOnly: false),
            country: Self.cleanedChart(payload.countryChart?.items ?? [], playableOnly: false),
            countryTitle: payload.countryChart?.title,
            countryCode: payload.country,
            countryName: payload.countryName)
    }

    /// GET /automix/meta?video_id=: BPM + key (+ structure when the
    /// server has measured it) for the AutoMix DJ transition.
    func automixMeta(videoId: String) async throws -> AutoMix.Meta {
        try await get("automix/meta", query: [
            URLQueryItem(name: "video_id", value: videoId),
        ])
    }

    /// Dedupe (by video id, else by song), keep the server's rank
    /// order, and fill any missing rank from position so a card
    /// never shows "#0".
    private static func cleanedChart(_ items: [TrendingItem],
                                     playableOnly: Bool) -> [TrendingItem] {
        var seen = Set<String>()
        var chart = items.filter { item in
            if playableOnly && !item.isPlayable { return false }
            let key = TrendingStore.normalizedId(item.videoId)
                ?? "\(item.artist.lowercased())|\(item.title.lowercased())"
            return seen.insert(key).inserted
        }
        // Only reorder when every entry carries a real rank; a
        // partially-ranked payload is already in chart order, and
        // sorting it would drag the rank-0 entries to the front.
        if chart.allSatisfy({ $0.rank > 0 }) {
            chart.sort { $0.rank < $1.rank }
        }
        for index in chart.indices where chart[index].rank <= 0 {
            chart[index].rank = index + 1
        }
        return chart
    }

    func suggest(_ query: String) async throws -> SuggestPayload {
        try await get("suggest", query: [URLQueryItem(name: "q", value: query)])
    }

    /// `timeout` bounds the whole call for first-paint fallbacks
    /// (artist page): local catalogue only, one attempt, no
    /// phone-side YouTube merge -- the caller needs an answer or an
    /// error inside the budget, never an infinite skeleton.
    func search(_ query: String, similar: Bool = true,
                timeout: TimeInterval? = nil) async throws -> SearchPayload {
        if let timeout {
            return try await get("search", query: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "k", value: "30"),
                URLQueryItem(name: "similar", value: similar ? "12" : "0"),
                URLQueryItem(name: "live", value: "0"),
            ], timeout: timeout)
        }
        // Day 1 YouTube search: the local catalogue is ~16k tracks, so a
        // song outside it never appears. Run the phone-side YouTube search
        // (user's own login, no server cookies) alongside the local one
        // and append its results after the local ones. Either side failing
        // still returns the other; the YouTube call has its own 12s cap
        // and never blocks the local results.
        async let local: SearchPayload = get("search", query: [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "k", value: "30"),
            URLQueryItem(name: "similar", value: similar ? "12" : "0"),
            URLQueryItem(name: "live", value: "0"),
        ])
        // Task, not async let, so the 700ms race below can cancel it.
        let ytTask = Task { await OnDeviceResolver.search(query: query, limit: 10) }
        let payload: SearchPayload
        do { payload = try await local } catch {
            try? await Task.sleep(nanoseconds: 800_000_000)
            payload = try await get("search", query: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "k", value: "30"),
                URLQueryItem(name: "similar", value: similar ? "12" : "0"),
                URLQueryItem(name: "live", value: "0"),
            ])
        }
        // Search-speed: local results must paint without waiting on
        // YouTube. Give YT 700ms to merge in when local already
        // answered; only await it fully when local found nothing.
        // Cancelling ytTask aborts its URLSession call, so the
        // task group cannot stall on the 12s YT cap.
        let ytResults: [Track]
        if payload.results.isEmpty {
            ytResults = await ytTask.value
        } else {
            ytResults = await withTaskGroup(of: [Track]?.self) { group in
                group.addTask { await ytTask.value }
                group.addTask {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                ytTask.cancel()
                return first ?? []
            }
        }
        guard !ytResults.isEmpty else { return payload }
        let haveIds = Set(payload.results.compactMap { $0.videoId })
        let fresh = ytResults.filter { t in
            guard let vid = t.videoId else { return false }
            return !haveIds.contains(vid)
        }
        guard !fresh.isEmpty else { return payload }
        return SearchPayload(results: payload.results + fresh,
                             similar: payload.similar, seed: payload.seed,
                             artistTracks: payload.artistTracks,
                             artistMatch: payload.artistMatch,
                             versions: payload.versions)
    }

    /// "Because of this" for one track, fetched separately after the
    /// search list is drawn. (dt/150) The inline similar expansion is
    /// what made cold searches take ~3s; fetching it here keeps the
    /// main search at ~0.66s.
    func similar(trackId: String, k: Int = 12) async throws -> [Track] {
        struct SimilarPayload: Codable { let items: [Track] }
        let payload: SimilarPayload = try await get("similar", query: [
            URLQueryItem(name: "track_id", value: trackId),
            URLQueryItem(name: "k", value: String(k)),
        ])
        return payload.items
    }

    func library() async throws -> LibraryPayload {
        try await get("library")
    }

    func playlist(id: String) async throws -> PlaylistPayload {
        try await get("playlists/\(id)")
    }

    /// Flow radio: same-feel tracks for a seed, from /personal/flow.
    /// The server blends the audio fingerprint with the listener's own
    /// session transitions, co-listening and content. Same Track shape
    /// as radio, so FeedPayload decodes it.
    func flow(seedVideoId: String, userId: String, exclude: [String] = []) async throws -> [Track] {
        let payload: FeedPayload = try await get("personal/flow", query: [
            URLQueryItem(name: "seed", value: seedVideoId),
            URLQueryItem(name: "user_id", value: userId),
            URLQueryItem(name: "k", value: "30"),
            URLQueryItem(name: "exclude", value: exclude.joined(separator: ",")),
        ])
        return payload.items.filter { $0.isPlayable }
    }

    /// Similar artist NAMES only (no catalogue tracks). The phone uses
    /// these names to search YouTube for songs by similar artists, so the
    /// queue can leave the catalogue behind while staying in the seed
    /// artist's world.
    func similarArtists(artist: String, limit: Int = 4) async throws -> [String] {
        struct Payload: Decodable { let artists: [String] }
        let payload: Payload = try await get("artists/similar", query: [
            URLQueryItem(name: "artist", value: artist),
            URLQueryItem(name: "limit", value: String(limit)),
        ])
        return payload.artists
    }

    /// Endless artist radio: the artist's own songs (unplayed first),
    /// similar artists and same-feel fingerprint tracks, in flow order.
    /// `exclude` is the ids already in the queue, so the radio never
    /// repeats a song that is already lined up.
    func artistRadio(artist: String, userId: String, exclude: [String] = []) async throws -> [Track] {
        let payload: FeedPayload = try await get("personal/artist_radio", query: [
            URLQueryItem(name: "artist", value: artist),
            URLQueryItem(name: "user_id", value: userId),
            URLQueryItem(name: "exclude", value: exclude.joined(separator: ",")),
            URLQueryItem(name: "k", value: "30"),
        ])
        return payload.items.filter { $0.isPlayable }
    }

    /// Bundle 182: `exclude` (ids already queued) joins the
    /// query, matching artistRadio/flow. Without it the server
    /// handed back queued tracks, enqueueNext deduped them to
    /// zero, and the tail starved. Server must honour exclude
    /// on feed?section=radio (see PLAYBACK.md); an old server
    /// ignoring the extra param degrades to today's behaviour.
    func radio(seedVideoId: String, userId: String, exclude: [String] = []) async throws -> [Track] {
        let payload: FeedPayload = try await get("feed", query: [
            URLQueryItem(name: "user_id", value: userId),
            URLQueryItem(name: "section", value: "radio"),
            URLQueryItem(name: "seed", value: seedVideoId),
            URLQueryItem(name: "exclude", value: exclude.joined(separator: ",")),
        ])
        return payload.items.filter { $0.isPlayable }
    }

    /// Server-measured per-track gain so a quiet master does not arrive at a
    /// much lower level than the track before it.
    func loudness(videoId: String) async -> Double? {
        struct Payload: Decodable {
            let ready: Bool?
            let factor: Double?
        }
        warmLock.lock()
        let firstLoudness = loudnessSeen.insert(videoId).inserted
        if loudnessSeen.count > 400 { loudnessSeen.removeAll() }
        warmLock.unlock()
        guard firstLoudness else { return nil }
        var comps = URLComponents(url: Self.base.appendingPathComponent("loudness"), resolvingAgainstBaseURL: false)
        comps?.queryItems = [URLQueryItem(name: "video_id", value: videoId)]
        guard let url = comps?.url,
              let (data, _) = try? await backgroundSession.data(for: URLRequest(url: url)),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return nil }
        guard payload.ready == true, let factor = payload.factor, factor.isFinite else { return nil }
        return factor
    }

    /// Ask the server to resolve a track before anyone taps it. This is resolve
    /// only by default, exactly like the web's `warmSlot(t, false)`: the web
    /// dropped background downloads because on the one-core server a download
    /// of a track nobody asked for starves the stream that is playing.
    func prepare(videoId: String, download: Bool = false) {
        // Build 156: prepare is bounded to the next 2 queue tracks
        // (Player.prepareNextTwo) plus explicit user downloads.
        // Dedupe here so repeat calls for the same track (track
        // start, dur-30, crossfade) cost one server request per
        // session, not a flood: 81 prepares in 10s at the DJ tap
        // (2026-12-21 16:01) bot-checked the VPS IP and the playing
        // track then 502'd. A failed prepare is forgotten below so
        // a later track start may retry it once.
        let key = videoId + (download ? "|dl" : "|warm")
        warmLock.lock()
        let isNew = warmed.insert(key).inserted
        if warmed.count > 400 { warmed.removeAll(); warmed.insert(key) }
        warmLock.unlock()
        guard isNew else { return }
        var components = URLComponents(url: Self.base.appendingPathComponent("audio/prepare"),
                                       resolvingAgainstBaseURL: false)
        var items = [
            URLQueryItem(name: "video_id", value: videoId),
            URLQueryItem(name: "kind", value: "m4a"),
        ]
        if download { items.append(URLQueryItem(name: "download", value: "1")) }
        components?.queryItems = items
        guard let url = components?.url else { return }
        backgroundSession.dataTask(with: url) { [weak self] _, response, error in
            // A failed warm is forgotten so the next appearance retries it,
            // instead of leaving that track cold for the whole session.
            let ok = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            if error != nil || !ok { self?.forgetWarm(key) }
        }.resume()
    }

    private let warmLock = NSLock()
    private var warmed = Set<String>()

    private func forgetWarm(_ videoId: String) {
        warmLock.lock(); warmed.remove(videoId); warmLock.unlock()
    }

    // Build 156: row/card onAppear warm() is deleted. Every visible
    // row firing /audio/prepare was the flood that bot-checked the
    // server IP; the phone resolves direct first anyway. The only
    // prepares left are Player.prepareNextTwo (next 2 queue tracks)
    // and explicit user downloads.

    /// Artist page first paint: `artist?fast=1` returns tracks /
    /// image / counts immediately with `partial: true` when the
    /// slow parts (releases, bio, similar) are not ready. Bounded
    /// at 12s so a hung server becomes error+retry on the page,
    /// never an infinite skeleton (datfootdive - Topic, build 85).
    func artist(_ name: String) async throws -> ArtistDetail {
        try await get("artist", query: [
            URLQueryItem(name: "name", value: name.themisPrimaryArtist),
            URLQueryItem(name: "fast", value: "1"),
        ], timeout: 12)
    }

    /// The slow artist parts (releases / bio / origin / similar),
    /// fetched in the background after the fast paint and merged
    /// in. Same ArtistDetail shape; fields it does not carry
    /// decode empty and the merge keeps the fast values.
    func artistExtras(_ name: String) async throws -> ArtistDetail {
        try await get("artist/extras", query: [
            URLQueryItem(name: "name", value: name.themisPrimaryArtist),
        ], timeout: 30)
    }

    /// Timed or plain lyrics for one track, through the authenticated session.
    /// The server needs title + artist to prove the match and duration to pick
    /// the right version: video_id alone always came back empty, which is why
    /// the lyrics panel said "No lyrics for this one" for every song.
    func lyrics(videoId: String, title: String, artist: String, durationMs: Int, translate: String? = nil, meanings: Bool = false) async throws -> LyricsPayload {
        var query = [
            URLQueryItem(name: "video_id", value: videoId),
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "artist", value: artist),
            URLQueryItem(name: "duration_ms", value: String(durationMs)),
        ]
        if let translate { query.append(URLQueryItem(name: "translate", value: translate)) }
        if meanings { query.append(URLQueryItem(name: "meanings", value: "1")) }
        return try await get("lyrics", query: query)
    }

    func markPlayed(_ track: Track, msPlayed: Int, learnedDurationMs: Int? = nil) {
        markEvent(track, eventType: "play", msPlayed: msPlayed, learnedDurationMs: learnedDurationMs)
    }

    /// Day 0: the outcome of one play session, posted once. The server
    /// only ever saw "play" before, so completion_ratio stayed 0 and
    /// the home never learned what actually gets finished or skipped.
    /// full_listen = played to the end (or past ~85%); skip = advanced
    /// away early. The advance source is tagged so a failure-driven
    /// advance never counts as a user skip.
    func markFullListen(_ track: Track, msPlayed: Int, learnedDurationMs: Int? = nil) {
        markEvent(track, eventType: "full_listen", msPlayed: msPlayed, learnedDurationMs: learnedDurationMs,
                  metadata: ["signal": "positive", "weight": 1])
    }

    func markSkipped(_ track: Track, msPlayed: Int, source: String, learnedDurationMs: Int? = nil) {
        // A user skip is an explicit NEGATIVE signal. A failure-
        // driven advance is not the user's taste: weight 0 there.
        let isUser = source == "user"
        markEvent(track, eventType: "skip", msPlayed: msPlayed, learnedDurationMs: learnedDurationMs,
                  metadata: ["advance_source": source,
                             "signal": isUser ? "negative" : "neutral",
                             "weight": isUser ? -1 : 0])
    }

    /// Day 0: what the home showed, so the ranking can be measured
    /// against what was actually seen (not just what was played).
    func markImpression(_ track: Track, shelf: String, position: Int) {
        markEvent(track, eventType: "impression", msPlayed: 0,
                  metadata: ["shelf": shelf, "position": position])
    }

    private func markEvent(_ track: Track, eventType: String, msPlayed: Int,
                           learnedDurationMs: Int? = nil, metadata: [String: Any]? = nil) {
        // Bundle198 private session: no play/skip/impression
        // signal leaves the phone while it is on.
        guard !PrivateSession.suppressesSignals else { return }
        guard let videoId = track.videoId else { return }
        // Send the title/artist/duration the app already knows, so the
        // server never mints a "Track <video id>" / "API Artist" stub for
        // a play it could have named. When the player measured the real
        // length from the file, send that instead of the catalogue value:
        // the server corrects the catalogue from it, so a wrong duration
        // never comes back on the next play.
        var body: [String: Any] = [
            "track_id": track.id,
            "video_id": videoId,
            "event_type": eventType,
            "ms_played": msPlayed,
            "title": track.title,
            "artist": track.artist,
            "duration_ms": learnedDurationMs ?? track.durationMs ?? 0,
        ]
        if let metadata { body["metadata"] = metadata }
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        var request = URLRequest(url: Self.base.appendingPathComponent("events"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        backgroundSession.dataTask(with: request) { _, _, _ in }.resume()
    }

    /// Bundle190: playback diag counters upload (counts only,
    /// privacy-safe: no track/user/device identifiers). Additive
    /// endpoint POST /diag/playback; fire-and-forget on the
    /// background session, completion reports only ok/not-ok.
    func uploadPlaybackDiag(counters: [String: Int], build: String,
                            completion: @escaping (Bool) -> Void) {
        let body: [String: Any] = ["platform": "ios", "build": build,
                                   "counters": counters]
        guard let data = try? JSONSerialization.data(withJSONObject: body)
        else { completion(false); return }
        var request = URLRequest(url: Self.base.appendingPathComponent("diag/playback"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = Self.sessionToken() {
            request.setValue("themis_session=\(token)", forHTTPHeaderField: "Cookie")
        }
        request.httpBody = data
        backgroundSession.dataTask(with: request) { _, response, _ in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            completion((200..<300).contains(code))
        }.resume()
    }

    // MARK: - Transport

    private struct EmptyReply: Decodable {}

    private func post(_ path: String, body: [String: Any]) async throws -> EmptyReply {
        var request = URLRequest(url: Self.base.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await perform(request)
        try Self.validate(data: data, response: response)
        return EmptyReply()
    }

    private func patch<T: Decodable>(_ path: String, body: [String: Any]) async throws -> T {
        var request = URLRequest(url: Self.base.appendingPathComponent(path))
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await perform(request)
        try Self.validate(data: data, response: response)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decoding("Bad payload from \(path): \(error.localizedDescription)")
        }
    }

    private func post<T: Decodable>(_ path: String, body: [String: Any],
                                    timeout: TimeInterval? = nil) async throws -> T {
        var request = URLRequest(url: Self.base.appendingPathComponent(path))
        if let timeout { request.timeoutInterval = timeout }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await perform(request)
        try Self.validate(data: data, response: response)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decoding("Bad payload from \(path): \(error.localizedDescription)")
        }
    }

    /// Turns the server's `{"detail": "…"}` into something the login screen can
    /// show instead of a bare status code.
    private static func validate(data: Data, response: URLResponse) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            if code == 401 {
                // Always unauthorized, even with a detail body: /me
                // returns {"detail":"not authenticated"}, and turning
                // that into .message made Session.restore keep a dead
                // token forever -- tabs open, profile blank "Listener",
                // every request 401ing (Dec 16). Callers key sign-out
                // off .unauthorized, so 401 must mean exactly that.
                throw APIError.unauthorized
            }
            if let text = detail(data) { throw APIError.message(text, code: code) }
            throw APIError.status(code)
        }
    }

    private static func detail(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let text = object["detail"] as? String, !text.isEmpty { return text }
        return nil
    }

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [],
                                   timeout: TimeInterval? = nil) async throws -> T {
        var components = URLComponents(url: Self.base.appendingPathComponent(path),
                                       resolvingAgainstBaseURL: false)
        components?.queryItems = query.isEmpty ? nil : query
        guard let url = components?.url else { throw APIError.transport("Bad URL for \(path)") }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        if let timeout { request.timeoutInterval = timeout }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await perform(request)
        try Self.validate(data: data, response: response)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decoding("Bad payload from \(path): \(error.localizedDescription)")
        }
    }

    /// Decodes any JSON object when the fields do not matter (playlist adds).
    struct AnyDecodable: Decodable {
        init(from decoder: Decoder) throws {}
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        var request = request
        // Attach the session explicitly. sessionToken() finds the
        // cookie in the jar whatever domain it was set under, but
        // URLSession only sends cookies matching the request host --
        // a token minted under an older host (sslip/IP era) opened
        // the tabs and played via ?t= while /me went out cookieless
        // and 401ed, leaving a blank profile. This is also what
        // makes the bundle 185 host switch session-safe: the
        // token rides every request whichever host serves it.
        if request.value(forHTTPHeaderField: "Cookie") == nil,
           let token = Self.sessionToken() {
            request.setValue("themis_session=\(token)", forHTTPHeaderField: "Cookie")
        }
        do {
            let result = try await session.data(for: request)
            // Bundle 185 fallback: a gateway error from the
            // primary host on a read retries once on dkit. Writes
            // never retry on an HTTP response (the server may
            // have applied them), and 401 never retries -- a dead
            // token is dead on both hosts, no silent re-login
            // loop and no masking a real sign-out.
            let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
            if [502, 503, 504].contains(status),
               Self.isRead(request),
               let retry = Self.fallbackRequest(request) {
                return try await session.data(for: retry)
            }
            return result
        } catch let error as URLError {
            // Never-reached-the-server failures (DNS, connect,
            // TLS) retry once on the fallback host for reads AND
            // writes: nothing was applied, so no double-post.
            // Timeout / connection-lost stay unretried for writes
            // (the request may have landed); reads retry those too.
            let neverReached: [URLError.Code] = [
                .cannotFindHost, .dnsLookupFailed,
                .cannotConnectToHost, .secureConnectionFailed,
            ]
            let readOnly: [URLError.Code] = [
                .timedOut, .networkConnectionLost,
            ]
            if neverReached.contains(error.code)
                || (Self.isRead(request) && readOnly.contains(error.code)),
               let retry = Self.fallbackRequest(request) {
                do {
                    return try await session.data(for: retry)
                } catch {
                    throw APIError.transport(error.localizedDescription)
                }
            }
            throw APIError.transport(error.localizedDescription)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
    }

    private static func isRead(_ request: URLRequest) -> Bool {
        ["GET", "HEAD"].contains(request.httpMethod ?? "GET")
    }

    /// The same request on the fallback host, or nil when the
    /// request is not on the primary host (already fallback, or
    /// some other host entirely -- never rewrite those).
    private static func fallbackRequest(_ request: URLRequest) -> URLRequest? {
        guard let url = request.url, url.host == base.host,
              var components = URLComponents(url: url,
                                             resolvingAgainstBaseURL: false)
        else { return nil }
        components.host = fallbackBase.host
        guard let fallbackURL = components.url else { return nil }
        var retry = request
        retry.url = fallbackURL
        return retry
    }
}

/// GET /personal/home/more: one page of "More from <artist>" shelves.
/// `hasMore` is false when the last seed has been served; `totalSeeds`
/// is how many seeds (followed artists + artists of liked songs) exist.
struct HomeMorePayload: Decodable {
    let shelves: [Shelf]
    let hasMore: Bool
    let totalSeeds: Int

    enum CodingKeys: String, CodingKey {
        case shelves
        case hasMore = "has_more"
        case totalSeeds = "total_seeds"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shelves = (try c.decodeIfPresent([Shelf].self, forKey: .shelves)) ?? []
        hasMore = (try c.decodeIfPresent(Bool.self, forKey: .hasMore)) ?? false
        totalSeeds = (try c.decodeIfPresent(Int.self, forKey: .totalSeeds)) ?? 0
    }
}

/// GET /genres: one entry per genre family, biggest first.
struct GenreBrowseItem: Decodable {
    let genre: String
    let count: Int
    let cover: String?
    /// Several covers for this genre, most-played first. The tiles rotate
    /// through them instead of showing one image forever.
    let covers: [String]
    var rotatingCover: String? { covers.isEmpty ? cover : covers[Calendar.current.ordinality(of: .day, in: .year, for: Date())! % covers.count] }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        genre = (try c.decodeIfPresent(String.self, forKey: .genre)) ?? ""
        count = (try c.decodeIfPresent(Int.self, forKey: .count)) ?? 0
        cover = try c.decodeIfPresent(String.self, forKey: .cover)
        covers = (try c.decodeIfPresent([String].self, forKey: .covers)) ?? []
    }

    private enum CodingKeys: String, CodingKey { case genre, count, cover, covers }
}

struct GenreBrowsePayload: Decodable {
    let items: [GenreBrowseItem]?
    let count: Int?
}

struct TastePayload: Decodable { let topArtists: [String]; let headline: String; let summary: String; enum CodingKeys: String, CodingKey { case topArtists="top_artists"; case headline; case summary } }
