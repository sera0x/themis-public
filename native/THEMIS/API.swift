import Foundation

enum APIError: Error, LocalizedError {
    case unauthorized
    case status(Int)
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .unauthorized: return "Not signed in"
        case .status(let code): return "Server returned \(code)"
        case .transport(let message): return message
        }
    }
}

/// Thin client over the existing FastAPI backend. The recommendation engine,
/// the yt-dlp resolver and the database all stay where they are; this app is
/// a native face on the same JSON API the web player uses.
final class API: @unchecked Sendable {
    static let shared = API()

    static let base = URL(string: "https://162-35-186-116.sslip.io")!

    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = .shared
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
    }

    // MARK: - Session

    /// The signed session token. AVPlayer has no cookie jar of its own, so the
    /// media URL carries the same token the web build keeps in a cookie.
    nonisolated static func sessionToken() -> String? {
        let cookies = HTTPCookieStorage.shared.cookies ?? []
        return cookies.first { $0.name == "themis_session" && !$0.value.isEmpty }?.value
    }

    nonisolated static func clearSession() {
        for cookie in HTTPCookieStorage.shared.cookies ?? [] where cookie.name == "themis_session" {
            HTTPCookieStorage.shared.deleteCookie(cookie)
        }
    }

    // MARK: - URLs

    nonisolated static func artURL(videoId: String, size: Int) -> URL? {
        var components = URLComponents(url: base.appendingPathComponent("artwork"),
                                       resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "video_id", value: videoId),
            URLQueryItem(name: "size", value: String(max(64, min(size, 1280)))),
        ]
        return components?.url
    }

    /// What AVPlayer should load. `kind=m4a` because AVFoundation decodes AAC
    /// but not Opus-in-WebM, and yt-dlp's Opus rendition is the default for a
    /// browser user agent.
    nonisolated static func audioURL(videoId: String) -> URL? {
        var components = URLComponents(url: base.appendingPathComponent("audio"),
                                       resolvingAgainstBaseURL: false)
        var items = [
            URLQueryItem(name: "video_id", value: videoId),
            URLQueryItem(name: "kind", value: "m4a"),
        ]
        if let token = sessionToken() {
            items.append(URLQueryItem(name: "t", value: token))
        }
        components?.queryItems = items
        return components?.url
    }

    nonisolated static func motionArtURL(artist: String, album: String) -> URL? {
        var components = URLComponents(url: base.appendingPathComponent("motion-art"),
                                       resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "artist", value: artist),
            URLQueryItem(name: "album", value: album),
        ]
        return components?.url
    }

    // MARK: - Calls

    func login(username: String, password: String) async throws {
        let body: [String: Any] = ["username": username, "password": password]
        let data = try JSONSerialization.data(withJSONObject: body)
        var request = URLRequest(url: Self.base.appendingPathComponent("auth/password"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        let (_, response) = try await perform(request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw APIError.unauthorized }
        guard (200..<300).contains(code) else { throw APIError.status(code) }
        // The cookie arrives on the login response; URLSession stores it in the
        // shared storage only if it is offered with a path/expiry, so verify.
        if Self.sessionToken() == nil { throw APIError.transport("No session cookie was stored") }
    }

    func logout() {
        Self.clearSession()
    }

    func me() async throws -> Me {
        try await get("me")
    }

    func home(userId: String) async throws -> [Shelf] {
        let payload: HomePayload = try await get("personal/home", query: [
            URLQueryItem(name: "user_id", value: userId),
            URLQueryItem(name: "k", value: "20"),
        ])
        return payload.shelves.filter { !$0.items.isEmpty }
    }

    func feed(userId: String, section: String, k: Int = 30) async throws -> [Track] {
        let payload: FeedPayload = try await get("feed", query: [
            URLQueryItem(name: "user_id", value: userId),
            URLQueryItem(name: "section", value: section),
            URLQueryItem(name: "k", value: String(k)),
        ])
        return payload.items.filter { $0.isPlayable }
    }

    func search(_ query: String) async throws -> SearchPayload {
        try await get("search", query: [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "k", value: "30"),
        ])
    }

    func library() async throws -> LibraryPayload {
        try await get("library")
    }

    func playlist(id: String) async throws -> PlaylistPayload {
        try await get("playlists/\(id)")
    }

    func radio(seedVideoId: String, userId: String) async throws -> [Track] {
        let payload: FeedPayload = try await get("feed", query: [
            URLQueryItem(name: "user_id", value: userId),
            URLQueryItem(name: "section", value: "radio"),
            URLQueryItem(name: "seed", value: seedVideoId),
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
        guard let payload: Payload = try? await get("loudness", query: [
            URLQueryItem(name: "video_id", value: videoId),
        ]) else { return nil }
        guard payload.ready == true, let factor = payload.factor, factor.isFinite else { return nil }
        return factor
    }

    /// Ask the server to fetch the next track before the queue gets to it. A
    /// cold track is a yt-dlp resolve plus a download on one core, so starting
    /// that during the current song removes the wait at the next one.
    func prepare(videoId: String) {
        var components = URLComponents(url: Self.base.appendingPathComponent("audio/prepare"),
                                       resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "video_id", value: videoId),
            URLQueryItem(name: "download", value: "1"),
            URLQueryItem(name: "kind", value: "m4a"),
        ]
        guard let url = components?.url else { return }
        session.dataTask(with: url) { _, _, _ in }.resume()
    }

    func markPlayed(_ track: Track, msPlayed: Int) {
        guard let videoId = track.videoId else { return }
        let body: [String: Any] = [
            "video_id": videoId,
            "event_type": "play",
            "ms_played": msPlayed,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        var request = URLRequest(url: Self.base.appendingPathComponent("events"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        session.dataTask(with: request) { _, _, _ in }.resume()
    }

    // MARK: - Transport

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        var components = URLComponents(url: Self.base.appendingPathComponent(path),
                                       resolvingAgainstBaseURL: false)
        components?.queryItems = query.isEmpty ? nil : query
        guard let url = components?.url else { throw APIError.transport("Bad URL for \(path)") }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await perform(request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw APIError.unauthorized }
        guard (200..<300).contains(code) else { throw APIError.status(code) }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.transport("Bad payload from \(path): \(error.localizedDescription)")
        }
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
    }
}
