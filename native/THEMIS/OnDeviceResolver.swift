import Foundation

/// Resolves a YouTube audio URL *on the phone*, the way the working
/// open-source players do (LovelyMusic-iOS, SmartTubeIOS).
///
/// The server resolves from the VPS, so the googlevideo link it hands back
/// is tied to the VPS's IP (`ip=162.35.186.116`) and Google refuses it when
/// the phone (a different IP) tries to play it. Resolving on the phone
/// makes the link belong to the phone, so AVPlayer can actually play it.
///
/// The client that still returns direct, plain googlevideo URLs is
/// ANDROID_VR (Oculus Quest 3), version 1.65.10. ANDROID and WEB return 403
/// or ciphered URLs from the player endpoint — those were the two clients
/// this file used before, which is why the phone's resolve kept failing and
/// falling back to the server proxy. Two details matter and both are
/// required:
///   1. The body must include playbackContext.html5Preference =
///      HTML5_PREF_WANTS, or YouTube returns SABR-only URLs that AVPlayer
///      cannot play.
///   2. The googlevideo CDN validates the User-Agent, Origin and Referer on
///      the stream URL itself. The returned `headers` must be injected into
///      the AVURLAsset (AVURLAssetHTTPHeaderFieldsKey); handing AVPlayer a
///      bare URL makes it send Apple's default UA and Google can 403 it.
///
/// Falls back to VISIONOS (yt-dlp's current first-choice JS-less client,
/// also no PO token) if ANDROID_VR fails, then nil and the caller uses the
/// server proxy. Never returns a signatureCipher URL (no deciphering).
enum OnDeviceResolver {
    /// The headers the player must send when it fetches this URL.
    struct Resolved {
        let url: URL
        let headers: [String: String]
        /// Which client minted the URL ("VR" or "VISION"): the client a
        /// playback 403 is blamed on (56a failover).
        let client: String
        /// YouTube's per-track loudness figure, when the player response
        /// carried one (56a loudness). Nil when absent.
        let loudnessDb: Double?
        /// The chosen audio itag (139 = 48k, 140 = 128k, 141 = 256k):
        /// the claimed bitrate for stats for nerds (56a).
        let itag: Int
    }

    /// What one player-endpoint attempt came back with. A refusal
    /// (403/404/410 or a permanent playability verdict) stands the
    /// client down; anything uninterpretable blames nobody.
    enum AttemptOutcome {
        case ok(Resolved)
        case refused(String)
        case unreachable(String)
        var resolved: Resolved? {
            if case .ok(let r) = self { return r }
            return nil
        }
    }

    private static let vrVersion = "1.65.10"
    private static let vrUA = "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"
    private static let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15"
    private static let visionVersion = "1.02"
    private static let visionUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

    // 1.17dr: the resolve used to wait for a full YouTube watch page (a
    // megabyte on 3G, 15 s timeout) BEFORE the small player request, then
    // try the two clients one after the other. Now: no watch page on the
    // fast path, both clients race, results are cached until their own
    // expiry, and callers share one request per track (seven call sites
    // in Player ask for the same videoId).
    private static let state = NSLock()
    private static var cache: [String: (resolved: Resolved, expires: Date)] = [:]
    private static var inflight: [String: Task<Resolved?, Never>] = [:]
    private static var visitorData: String? = UserDefaults.standard.string(forKey: "odr.visitorData")

    // (56a) Failover state machine (Opentune's, adapted). A client that
    // is refused (403/404/410) for a video is stood down for that video
    // for 10 min; three refusals on different tracks without a success
    // stand it down app-wide for 10 min. The client that last served a
    // track is preferred next. A permanent verdict (age gate, region,
    // private, takedown, paid) is remembered per video for 10 min so
    // upper layers stop re-walking a dead end. In-memory only: a
    // restart clears it, which is the safe direction.
    private static var stoodDownVideo: [String: [String: Date]] = [:]
    private static var stoodDownApp: [String: Date] = [:]
    private static var refusalStreak: [String: Int] = [:]
    private static var permanentVerdicts: [String: Date] = [:]
    private static let standDownInterval: TimeInterval = 600
    private static var preferredClient: String? {
        get { UserDefaults.standard.string(forKey: "odr.preferredClient") }
        set { UserDefaults.standard.set(newValue, forKey: "odr.preferredClient") }
    }

    /// (58) Warm the session shortly after launch: fetch the visitor data
    /// now, so the first resolve doesn't pay for the watch-page fetch.
    static func warmUp() async {
        if visitorData == nil {
            await fetchVisitorData()
        }
    }

    static func resolve(videoId: String, quality: String) async -> Resolved? {
        let key = videoId + "|" + quality
        let task: Task<Resolved?, Never> = state.withLock {
            if let hit = cache[key], hit.expires > Date() {
                let value: Resolved? = hit.resolved
                return Task<Resolved?, Never> { value }
            }
            if let running = inflight[key] { return running }
            let started = Task<Resolved?, Never> { await resolveUncached(videoId: videoId, quality: quality) }
            inflight[key] = started
            return started
        }
        let result = await task.value
        state.withLock {
            inflight[key] = nil
            if let r = result { cache[key] = (r, expiry(of: r.url)) }
        }
        return result
    }

    // MARK: - YouTube search (Day 1, 2026-12-07)

    /// Search YouTube directly from the phone (youtubei v1/search), using
    /// the user's own YouTube login when signed in -- the same auth the
    /// player resolve already sends. The server's YouTube Music search is
    /// dead (its headers file is missing, and restoring it would mean
    /// YouTube cookies on the server, which the user ruled out), and the
    /// local catalogue is only ~16k tracks, so a song outside it never
    /// appears in search. This runs alongside the local search and the
    /// app merges the two: local results first, YouTube results after.
    /// Returns [] on any failure (wave, signed out, parse) so the local
    /// search is never slowed or broken by it.
    static func search(query: String, limit: Int = 10) async -> [Track] {
        let vd = state.withLock { visitorData }
        var clientDict: [String: Any] = [
            "clientName": "WEB", "clientVersion": "2.20240101.00.00",
            "hl": "en", "gl": "US",
        ]
        if let vd { clientDict["visitorData"] = vd }
        let body: [String: Any] = [
            "context": ["client": clientDict],
            "query": query,
        ]
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/search?prettyPrint=false"),
              let data = try? JSONSerialization.data(withJSONObject: body) else { return [] }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2", forHTTPHeaderField: "X-Youtube-Client-Name")
        request.setValue("2.20240101.00.00", forHTTPHeaderField: "X-Youtube-Client-Version")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue(safariUA, forHTTPHeaderField: "User-Agent")
        if let vd { request.setValue(vd, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        let auth = await MainActor.run {
            (YouTubeAuth.shared.cookieHeader,
             YouTubeAuth.shared.authorizationHeader,
             YouTubeAuth.shared.isSignedIn)
        }
        if let cookie = auth.0 {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        } else {
            request.setValue("PREF=hl=en&tz=UTC; SOCS=CAI", forHTTPHeaderField: "Cookie")
        }
        if let authorization = auth.1 {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        if auth.2 {
            request.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")
        }
        request.httpBody = data
        request.timeoutInterval = 12
        guard let (payload, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return [] }
        return parseSearchResults(json, limit: limit)
    }

    /// Walk the search response for videoRenderer dicts (they sit deep
    /// inside sectionListRenderer/itemSectionRenderer). Each becomes a
    /// Track: id "yt:<videoId>" so it never collides with a catalogue id.
    private static func parseSearchResults(_ json: [String: Any], limit: Int) -> [Track] {
        var out: [Track] = []
        var seen: Set<String> = []
        func runsText(_ node: [String: Any]?, key: String) -> String {
            guard let runs = node?[key] as? [String: Any],
                  let arr = runs["runs"] as? [[String: Any]] else { return "" }
            return arr.compactMap { $0["text"] as? String }.joined()
        }
        func walk(_ node: Any) {
            guard out.count < limit else { return }
            if let dict = node as? [String: Any] {
                if let vr = dict["videoRenderer"] as? [String: Any],
                   let videoId = vr["videoId"] as? String, !videoId.isEmpty,
                   !seen.contains(videoId) {
                    seen.insert(videoId)
                    let title = runsText(vr, key: "title")
                    let artist = runsText(vr, key: "longBylineText")
                    var thumb: String? = nil
                    if let t = vr["thumbnail"] as? [String: Any],
                       let thumbs = t["thumbnails"] as? [[String: Any]],
                       let last = thumbs.last?["url"] as? String {
                        thumb = last
                    }
                    var durationMs: Int? = nil
                    if let len = vr["lengthText"] as? [String: Any],
                       let simple = len["simpleText"] as? String {
                        let parts = simple.split(separator: ":").compactMap { Int($0) }
                        if parts.count == 2 {
                            durationMs = (parts[0] * 60 + parts[1]) * 1000
                        } else if parts.count == 3 {
                            durationMs = ((parts[0] * 60 + parts[1]) * 60 + parts[2]) * 1000
                        }
                    }
                    if !title.isEmpty {
                        out.append(Track(id: "yt:" + videoId, videoId: videoId,
                                         title: title, artist: artist.isEmpty ? "YouTube" : artist,
                                         durationMs: durationMs, thumbnail: thumb))
                    }
                }
                for v in dict.values { walk(v) }
            } else if let arr = node as? [Any] {
                for v in arr { walk(v) }
            }
        }
        walk(json)
        return out
    }

    /// googlevideo links carry their own `expire` (epoch seconds).
    private static func expiry(of url: URL) -> Date {
        if let e = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "expire" })?.value,
           let t = TimeInterval(e) {
            return Date(timeIntervalSince1970: t - 600)
        }
        return Date().addingTimeInterval(3600)
    }

    private static func resolveUncached(videoId: String, quality: String) async -> Resolved? {
        // A permanent verdict (age gate, region, private...) means the
        // player endpoint already said no for this video: do not re-walk.
        if permanentVerdictActive(videoId: videoId) {
            PlaybackDiag.note("permanent verdict for \(videoId), not re-walking")
            return nil
        }
        let wantItag = quality == "low" ? 139 : 140
        let started = Date()
        var result = await race(videoId: videoId, wantItag: wantItag)
        if result == nil, visitorData == nil {
            // Both clients failed and we have no visitor id yet: only now
            // pay for the heavy watch page, once, and try again.
            await fetchVisitorData()
            if visitorData != nil { result = await race(videoId: videoId, wantItag: wantItag) }
        }
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        if result != nil {
            PlaybackDiag.bump("resolve-ok")
            PlaybackDiag.note("resolved \(videoId) in \(ms) ms")
        } else {
            PlaybackDiag.bump("resolve-fail")
            PlaybackDiag.note("resolve failed for \(videoId) after \(ms) ms")
        }
        return result
    }

    /// Both clients at once (minus any stood down for this video); the
    /// first good answer wins and becomes the preferred client next
    /// time. A refusal is recorded inside attempt(), so a client that
    /// 403s is stood down even when the other client wins the race.
    private static func race(videoId: String, wantItag: Int) async -> Resolved? {
        // (58) Lead with the last-working client: try it alone first. A
        // good answer returns at once instead of racing both clients, so
        // a repeat track resolves in one request instead of two. If it
        // fails, fall through to racing both (a refusal stands it down
        // inside attempt(), so the race below will not retry it).
        if let pref = preferredClient, !isStoodDown(client: pref, videoId: videoId) {
            if let r = await attempt(videoId: videoId, wantItag: wantItag, vr: pref == "VR").resolved {
                recordPreferred(client: r.client)
                return r
            }
        }
        let tryVR = !isStoodDown(client: "VR", videoId: videoId)
        let tryVision = !isStoodDown(client: "VISION", videoId: videoId)
        if !tryVR, !tryVision {
            PlaybackDiag.noteResolve("race", "both clients stood down for \(videoId)")
            return nil
        }
        return await withTaskGroup(of: Resolved?.self) { group in
            if tryVR { group.addTask { await attempt(videoId: videoId, wantItag: wantItag, vr: true).resolved } }
            if tryVision { group.addTask { await attempt(videoId: videoId, wantItag: wantItag, vr: false).resolved } }
            for await r in group {
                if let r {
                    group.cancelAll()
                    recordPreferred(client: r.client)
                    return r
                }
            }
            return nil
        }
    }

    // MARK: - Failover state machine (56a)

    enum ProbeVerdict { case ok, refused, unreachable }

    /// Validate one probe / first-chunk response the way Opentune does:
    /// 2xx or 416, an audio content type, and at least 16 KB of body
    /// actually arriving. 403/404/410 is a refusal (stand the minting
    /// client down); anything else uninterpretable blames nobody.
    static func probeVerdict(status: Int, contentType: String?, bodyCount: Int) -> ProbeVerdict {
        if [403, 404, 410].contains(status) { return .refused }
        guard status == 416 || (200...299).contains(status) else { return .unreachable }
        guard (contentType ?? "").lowercased().hasPrefix("audio/") else { return .unreachable }
        guard bodyCount >= 16 * 1024 else { return .unreachable }
        return .ok
    }

    /// Test-fetch a resolved URL before it reaches the player (Opentune's
    /// probe): a 2 MB range matching the real playback chunk size, with
    /// the minting client's headers. The song cache loader uses the same
    /// validation as its first chunk, so the probe and the cache share
    /// one fetch instead of downloading the first 2 MB twice.
    static func probe(url: URL, headers: [String: String]) async -> ProbeVerdict {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("bytes=0-2097151", forHTTPHeaderField: "Range")
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        request.timeoutInterval = 6
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return .unreachable }
        return probeVerdict(status: http.statusCode,
                            contentType: http.value(forHTTPHeaderField: "Content-Type"),
                            bodyCount: data.count)
    }

    /// A playback 403/404/410 for a URL this client minted (reported by
    /// the player's watchdog): evict the cached URL, stand the client
    /// down for the video, and clear the preferred client so the next
    /// resolve does not lead with it.
    static func reportPlaybackRefused(videoId: String, client: String, httpCode: Int) {
        guard [403, 404, 410].contains(httpCode) else { return }
        state.withLock {
            cache.removeValue(forKey: videoId + "|high")
            cache.removeValue(forKey: videoId + "|low")
        }
        recordRefusal(client: client, videoId: videoId)
        if preferredClient == client { preferredClient = nil }
    }

    private static func isStoodDown(client: String, videoId: String) -> Bool {
        state.withLock {
            let now = Date()
            if let until = stoodDownApp[client], until > now { return true }
            if let until = stoodDownVideo[client]?[videoId], until > now { return true }
            return false
        }
    }

    private static func recordRefusal(client: String, videoId: String) {
        state.withLock {
            let until = Date().addingTimeInterval(standDownInterval)
            stoodDownVideo[client, default: [:]][videoId] = until
            let streak = (refusalStreak[client] ?? 0) + 1
            refusalStreak[client] = streak
            if streak >= 3 {
                stoodDownApp[client] = until
                refusalStreak[client] = 0
                PlaybackDiag.noteResolve(client, "stood down app-wide 10 min (3 refusals)")
            }
        }
    }

    private static func recordSuccess(client: String) {
        state.withLock { refusalStreak[client] = 0 }
    }

    private static func recordPreferred(client: String) {
        preferredClient = client
    }

    private static func permanentVerdictActive(videoId: String) -> Bool {
        state.withLock {
            guard let until = permanentVerdicts[videoId] else { return false }
            return until > Date()
        }
    }

    private static func recordPermanentVerdict(videoId: String) {
        state.withLock {
            permanentVerdicts[videoId] = Date().addingTimeInterval(standDownInterval)
        }
    }

    // MARK: - visitor data (fallback only)

    private static func fetchVisitorData() async {
        guard let url = URL(string: "https://www.youtube.com/watch?v=aqz-KE-bpKQ&bpctr=9999999999&has_verified=1") else { return }
        var request = URLRequest(url: url)
        request.setValue(safariUA, forHTTPHeaderField: "User-Agent")
        request.setValue("PREF=hl=en&tz=UTC; SOCS=CAI", forHTTPHeaderField: "Cookie")
        request.timeoutInterval = 20
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return }
        let body = String(data: data, encoding: .utf8) ?? ""
        if let vd = extract(body, after: "\"visitorData\":\"", until: "\"") { remember(vd) }
    }

    private static func remember(_ vd: String) {
        guard !vd.isEmpty else { return }
        state.withLock { visitorData = vd }
        UserDefaults.standard.set(vd, forKey: "odr.visitorData")
    }

    private static func extract(_ text: String, after marker: String, until terminator: Character) -> String? {
        guard let start = text.range(of: marker)?.upperBound else { return nil }
        let rest = text[start...]
        guard let end = rest.firstIndex(of: terminator) else { return nil }
        let value = String(rest[..<end])
        return value.isEmpty ? nil : value
    }

    // MARK: - Player request

    private static func attempt(videoId: String, wantItag: Int, vr: Bool) async -> AttemptOutcome {
        let tag = vr ? "VR" : "VISION"
        let client: [String: Any]
        let userAgent: String
        let clientName: String
        let clientVersion: String
        if vr {
            client = [
                "clientName": "ANDROID_VR", "clientVersion": vrVersion,
                "deviceMake": "Oculus", "deviceModel": "Quest 3",
                "osName": "Android", "osVersion": "12L", "androidSdkVersion": 32,
                "hl": "en", "gl": "US",
            ]
            userAgent = vrUA
            clientName = "28"
            clientVersion = vrVersion
        } else {
            client = [
                "clientName": "VISIONOS", "clientVersion": visionVersion,
                "deviceMake": "Apple", "deviceModel": "Vision Pro",
                "osName": "iOS", "osVersion": "26.0",
                "hl": "en", "gl": "US",
            ]
            userAgent = visionUA
            clientName = "101"
            clientVersion = visionVersion
        }
        let vd = state.withLock { visitorData }
        var clientDict = client
        if let vd { clientDict["visitorData"] = vd }
        let body: [String: Any] = [
            "videoId": videoId,
            "context": ["client": clientDict],
            "playbackContext": ["contentPlaybackContext": [
                "html5Preference": "HTML5_PREF_WANTS",
            ]],
            "racyCheckOk": true,
            "contentCheckOk": true,
        ]
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false"),
              let data = try? JSONSerialization.data(withJSONObject: body) else { return .unreachable("could not build player request") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(clientName, forHTTPHeaderField: "X-Youtube-Client-Name")
        request.setValue(clientVersion, forHTTPHeaderField: "X-Youtube-Client-Version")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let vd { request.setValue(vd, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        // (1.17ds) Per-user YouTube login: when signed in, send the
        // account's cookies + SAPISIDHASH instead of the anonymous
        // static cookie, so YouTube treats the request as the user's
        // own instead of a datacenter bot. Anonymous when signed out.
        let auth = await MainActor.run {
            (YouTubeAuth.shared.cookieHeader,
             YouTubeAuth.shared.authorizationHeader,
             YouTubeAuth.shared.isSignedIn)
        }
        if let cookie = auth.0 {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        } else {
            request.setValue("PREF=hl=en&tz=UTC; SOCS=CAI", forHTTPHeaderField: "Cookie")
        }
        if let authorization = auth.1 {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        if auth.2 {
            request.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")
        }
        request.httpBody = data
        request.timeoutInterval = 20

        let payload: Data
        let response: URLResponse
        do {
            (payload, response) = try await URLSession.shared.data(for: request)
        } catch {
            if (error as? URLError)?.code != .cancelled {
                PlaybackDiag.noteResolve(tag, "request failed: \((error as NSError).code) \(error.localizedDescription)")
            }
            return .unreachable("request failed")
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            PlaybackDiag.noteResolve(tag, "HTTP \(http.statusCode)")
            if [403, 404, 410].contains(http.statusCode) {
                recordRefusal(client: tag, videoId: videoId)
                return .refused("HTTP \(http.statusCode)")
            }
            return .unreachable("HTTP \(http.statusCode)")
        }
        guard let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
            PlaybackDiag.noteResolve(tag, "unreadable answer")
            return .unreachable("unreadable answer")
        }
        // Keep the visitor id YouTube hands back: later requests reuse it
        // (and it survives a relaunch) with no watch-page fetch.
        if let ctx = json["responseContext"] as? [String: Any],
           let fresh = ctx["visitorData"] as? String, fresh != vd { remember(fresh) }
        if let playability = json["playabilityStatus"] as? [String: Any],
           let status = playability["status"] as? String, status != "OK" {
            let reason = (playability["reason"] as? String) ?? ""
            PlaybackDiag.noteResolve(tag, "\(status) \(reason)")
            // Permanent verdicts (age gate, region block, private /
            // takedown, paid): re-walking the same video will not change
            // the answer, so remember it for 10 min and stand the client
            // down for this video.
            let lower = reason.lowercased()
            let permanent = status == "LOGIN_REQUIRED" || status == "UNPLAYABLE"
                || lower.contains("unavailable") || lower.contains("private")
                || lower.contains("no longer") || lower.contains("removed")
                || lower.contains("not available in your country")
            if permanent {
                recordPermanentVerdict(videoId: videoId)
                recordRefusal(client: tag, videoId: videoId)
                return .refused("\(status) \(reason)")
            }
            return .unreachable("\(status) \(reason)")
        }
        guard let streaming = json["streamingData"] as? [String: Any],
              let formats = streaming["adaptiveFormats"] as? [[String: Any]] else {
            PlaybackDiag.noteResolve(tag, "no streamingData")
            return .unreachable("no streamingData")
        }
        // AAC only: AVPlayer cannot play Opus-in-WebM.
        let audio = formats.filter { ($0["mimeType"] as? String ?? "").contains("audio/mp4") }
        let pick = audio.first { ($0["itag"] as? Int) == wantItag }
            ?? audio.first { ($0["itag"] as? Int) == 140 }
            ?? audio.first { ($0["itag"] as? Int) == 139 }
            ?? audio.first { ($0["itag"] as? Int) == 141 }
            ?? audio.first
        guard let chosen = pick else {
            PlaybackDiag.noteResolve(tag, "no AAC format")
            return .unreachable("no AAC format")
        }
        guard let link = chosen["url"] as? String, let streamURL = URL(string: link) else {
            PlaybackDiag.noteResolve(tag, "ciphered (no plain url)")
            return .unreachable("ciphered (no plain url)")
        }
        PlaybackDiag.noteResolve(tag, "ok itag \(chosen["itag"] as? Int ?? 0)" + (auth.2 ? " auth" : ""))
        // (56a) Loudness: YouTube ships a per-track loudness figure.
        // Read it from the chosen format, falling back to
        // playerConfig.audioConfig. It is the gain source for the
        // loudness tap (no server measurement needed, and it works for
        // phone-first tracks the server never cached).
        var loudnessDb: Double? = chosen["loudnessDb"] as? Double
        if loudnessDb == nil,
           let pc = json["playerConfig"] as? [String: Any],
           let ac = pc["audioConfig"] as? [String: Any] {
            loudnessDb = ac["loudnessDb"] as? Double
        }
        // The CDN checks these against the client that asked for the URL.
        let headers = [
            "User-Agent": userAgent,
            "Origin": "https://www.youtube.com",
            "Referer": "https://www.youtube.com/",
        ]
        recordSuccess(client: tag)
        return .ok(Resolved(url: streamURL, headers: headers, client: tag, loudnessDb: loudnessDb, itag: chosen["itag"] as? Int ?? 0))
    }
}
