import Foundation

/// Resolves a YouTube audio URL *on the phone*, the way SimpMusic does.
///
/// The server resolves from the VPS, so the googlevideo link it hands back
/// is tied to the VPS's IP (`ip=162.35.186.116`) and Google refuses it when
/// the phone (a different IP) tries to play it. Resolving on the phone
/// makes the link belong to the phone, so AVPlayer can actually play it.
/// Falls back to nil on any failure and the caller uses the server proxy.
enum OnDeviceResolver {
    private static let apiKey = "AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8"

    /// The audio-only AAC itag to prefer: 140 (~128k) for high, 139 (~48k)
    /// for data saver. AVPlayer decodes AAC but not Opus-in-WebM.
    static func resolve(videoId: String, quality: String) async -> URL? {
        let wantItag = quality == "low" ? 139 : 140
        // ANDROID first: it returns plain URLs (no signature cipher) for
        // most videos. WEB is the fallback if ANDROID is refused.
        if let url = await resolveWithClient(videoId: videoId, wantItag: wantItag, android: true) {
            return url
        }
        return await resolveWithClient(videoId: videoId, wantItag: wantItag, android: false)
    }

    private static func resolveWithClient(videoId: String, wantItag: Int, android: Bool) async -> URL? {
        let client: [String: Any]
        let userAgent: String
        if android {
            client = [
                "clientName": "ANDROID", "clientVersion": "19.09.37",
                "deviceMake": "Google", "deviceModel": "Pixel 7",
                "osName": "Android", "osVersion": "13", "androidSdkVersion": 33,
                "hl": "en", "gl": "US",
            ]
            userAgent = "com.google.android.youtube/19.09.37 (Linux; U; Android 13; en_US)"
        } else {
            client = ["clientName": "WEB", "clientVersion": "2.20240111.09.00"]
            userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        }
        let body: [String: Any] = [
            "videoId": videoId,
            "context": ["client": client],
            "playbackContext": ["contentPlaybackContext": [
                "vis": 0, "splay": false, "autoCaptionsDefaultOn": false,
                "autonavState": "STATE_OFF", "html5Preference": "HTML5_PREF_WANTS",
                "lactMilliseconds": "-1",
            ]],
            "racyCheckOk": true,
            "contentCheckOk": true,
        ]
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/player?key=\(apiKey)"),
              let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("2", forHTTPHeaderField: "X-Goog-Api-Format-Version")
        request.httpBody = data
        request.timeoutInterval = 8
        guard let (payload, _) = try? await URLSession.shared.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let streaming = json["streamingData"] as? [String: Any],
              let formats = streaming["adaptiveFormats"] as? [[String: Any]] else { return nil }
        // Prefer the exact itag; otherwise take any audio/mp4 format.
        let audio = formats.filter { ($0["mimeType"] as? String ?? "").contains("audio/mp4") }
        let pick = audio.first { ($0["itag"] as? Int) == wantItag }
            ?? audio.first { ($0["itag"] as? Int) == 140 }
            ?? audio.first { ($0["itag"] as? Int) == 139 }
            ?? audio.first
        guard let chosen = pick,
              let link = chosen["url"] as? String,
              let streamURL = URL(string: link) else { return nil }
        return streamURL
    }
}
