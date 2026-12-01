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
    }

    private static let vrVersion = "1.65.10"
    private static let vrUA = "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"
    private static let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15"
    private static let visionVersion = "1.02"
    private static let visionUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

    /// A watch-page session, fetched once and reused. Best effort: if the
    /// watch page cannot be read, the player request still goes out without
    /// visitor data / cookies.
    private struct Session {
        let visitorData: String?
        let ysc: String?
        let visitorInfo: String?
    }
    private static var session: Session?
    private static var sessionTask: Task<Session?, Never>?

    static func resolve(videoId: String, quality: String) async -> Resolved? {
        let wantItag = quality == "low" ? 139 : 140
        if let r = await resolveWithClient(videoId: videoId, wantItag: wantItag, vr: true) {
            return r
        }
        return await resolveWithClient(videoId: videoId, wantItag: wantItag, vr: false)
    }

    // MARK: - Session

    private static func session() async -> Session? {
        if let s = session { return s }
        if let t = sessionTask { return await t.value }
        let t = Task<Session?, Never> { await fetchSession() }
        sessionTask = t
        let s = await t.value
        session = s
        return s
    }

    private static func fetchSession() async -> Session? {
        guard let url = URL(string: "https://www.youtube.com/watch?v=aqz-KE-bpKQ&bpctr=9999999999&has_verified=1") else { return nil }
        var request = URLRequest(url: url)
        request.setValue(safariUA, forHTTPHeaderField: "User-Agent")
        request.setValue("PREF=hl=en&tz=UTC; SOCS=CAI", forHTTPHeaderField: "Cookie")
        // 3G needs longer than 8s for a full watch page; the session is
        // cached after the first success, so this is only slow once.
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return nil }
        let body = String(data: data, encoding: .utf8) ?? ""
        let visitorData = extract(body, after: "\"visitorData\":\"", until: "\"")
        var ysc: String?
        var visitorInfo: String?
        if let http = response as? HTTPURLResponse {
            let cookies = (http.allHeaderFields["Set-Cookie"] as? String) ?? ""
            ysc = extract(cookies, after: "YSC=", until: ";")
            visitorInfo = extract(cookies, after: "VISITOR_INFO1_LIVE=", until: ";")
        }
        return Session(visitorData: visitorData, ysc: ysc, visitorInfo: visitorInfo)
    }

    private static func extract(_ text: String, after marker: String, until terminator: Character) -> String? {
        guard let start = text.range(of: marker)?.upperBound else { return nil }
        let rest = text[start...]
        guard let end = rest.firstIndex(of: terminator) else { return nil }
        let value = String(rest[..<end])
        return value.isEmpty ? nil : value
    }

    // MARK: - Player request

    private static func resolveWithClient(videoId: String, wantItag: Int, vr: Bool) async -> Resolved? {
        let s = await session()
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
        var clientDict = client
        if let vd = s?.visitorData { clientDict["visitorData"] = vd }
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
              let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(clientName, forHTTPHeaderField: "X-Youtube-Client-Name")
        request.setValue(clientVersion, forHTTPHeaderField: "X-Youtube-Client-Version")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let vd = s?.visitorData { request.setValue(vd, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        var cookieParts = ["PREF=hl=en&tz=UTC", "SOCS=CAI"]
        if let y = s?.ysc { cookieParts.append("YSC=\(y)") }
        if let v = s?.visitorInfo { cookieParts.append("VISITOR_INFO1_LIVE=\(v)") }
        request.setValue(cookieParts.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        request.httpBody = data
        // The request that returns the stream URL. On 3G it routinely
        // takes longer than 8s; failing fast here is what threw the
        // phone back to the slow server proxy (20 min to start playing).
        request.timeoutInterval = 30
        guard let (payload, _) = try? await URLSession.shared.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return nil }
        if let playability = json["playabilityStatus"] as? [String: Any],
           let status = playability["status"] as? String, status != "OK" {
            return nil
        }
        guard let streaming = json["streamingData"] as? [String: Any],
              let formats = streaming["adaptiveFormats"] as? [[String: Any]] else { return nil }
        // AAC only: AVPlayer cannot play Opus-in-WebM.
        let audio = formats.filter { ($0["mimeType"] as? String ?? "").contains("audio/mp4") }
        let pick = audio.first { ($0["itag"] as? Int) == wantItag }
            ?? audio.first { ($0["itag"] as? Int) == 140 }
            ?? audio.first { ($0["itag"] as? Int) == 139 }
            ?? audio.first { ($0["itag"] as? Int) == 141 }
            ?? audio.first
        guard let chosen = pick,
              let link = chosen["url"] as? String,
              let streamURL = URL(string: link) else { return nil }
        // The CDN checks these against the client that asked for the URL.
        let headers = [
            "User-Agent": userAgent,
            "Origin": "https://www.youtube.com",
            "Referer": "https://www.youtube.com/",
        ]
        return Resolved(url: streamURL, headers: headers)
    }
}
