import Foundation

/// Where a track's audio comes from first (1.17dr).
///
/// PHONE FIRST (default): the stream URL is resolved on this phone, the way
/// SimpMusic does it. The request comes from the phone's own mobile IP, so
/// the googlevideo link belongs to the phone and plays here, and the VPS is
/// not asked to touch YouTube at all. The VPS proxy stays as the fallback.
///
/// PROXY FIRST (switch off in Settings > Playback route): the old route.
enum PlaybackRoute {
    static let key = "themis.phoneFirst"

    static var phoneFirst: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

/// Server-side warming (yt-dlp prepare/download on the one-core VPS). With
/// the phone resolving first it is pure extra load on a box YouTube is
/// already blocking, so it is skipped. Explicit user downloads do not go
/// through here.
@MainActor
enum ServerWarm {
    static func prepare(videoId: String, download: Bool = false) {
        guard !PlaybackRoute.phoneFirst else { return }
        API.shared.prepare(videoId: videoId, download: download)
    }
}

/// On-device proof of how playback started, no Mac needed. Shown in
/// Settings > Playback route.
enum PlaybackDiag {
    private static let d = UserDefaults.standard
    private static let counters = ["phone-first-start", "resolve-ok", "resolve-fail",
                                   "direct-ok", "direct-fail", "resolve-failed-use-proxy",
                                   "proxy-ok", "proxy-stall", "proxy-fail",
                                   "play-start-ok", "play-start-fail", "play-start-count"]

    static func bump(_ k: String) { d.set(d.integer(forKey: "pb.\(k)") + 1, forKey: "pb.\(k)") }

    /// (56a) Play-start metric: a start that reached confirmed playing,
    /// with the milliseconds it took to get first audio.
    static func recordPlayStart(ms: Double) {
        bump("play-start-ok")
        d.set(d.integer(forKey: "pb.play-start-count") + 1, forKey: "pb.play-start-count")
        d.set(d.double(forKey: "pb.play-start-ms") + ms, forKey: "pb.play-start-ms")
    }

    /// (56a) A start that failed before it ever played.
    static func recordPlayStartFail() { bump("play-start-fail") }

    /// (56a) Play-start numbers for the stats sheet.
    static var playStartStats: (ok: Int, fail: Int, avgMs: Double?) {
        let ok = d.integer(forKey: "pb.play-start-ok")
        let fail = d.integer(forKey: "pb.play-start-fail")
        let count = d.integer(forKey: "pb.play-start-count")
        let avg = count > 0 ? d.double(forKey: "pb.play-start-ms") / Double(count) : nil
        return (ok, fail, avg)
    }
    static func note(_ s: String) { NSLog("THEMIS playback: %@", s); d.set(s, forKey: "pb.last") }
    static func noteResolve(_ tag: String, _ s: String) {
        NSLog("THEMIS resolve %@: %@", tag, s)
        d.set(s, forKey: "pb.resolve.\(tag)")
    }

    static func reset() {
        for k in counters { d.removeObject(forKey: "pb.\(k)") }
        d.removeObject(forKey: "pb.play-start-ms")
        for k in ["pb.last", "pb.resolve.VR", "pb.resolve.VISION"] { d.removeObject(forKey: k) }
    }

    static var summary: String {
        func n(_ k: String) -> Int { d.integer(forKey: "pb.\(k)") }
        let ps = playStartStats
        let total = ps.ok + ps.fail
        let rate = total > 0 ? String(format: "%.0f%%", Double(ps.ok) / Double(total) * 100) : "-"
        let avg = ps.avgMs.map { String(format: "%.1f s", $0 / 1000) } ?? "-"
        return """
        phone starts \(n("phone-first-start")) | resolved \(n("resolve-ok")) failed \(n("resolve-fail")) | \
        direct played \(n("direct-ok")) failed \(n("direct-fail")) | proxy after failed resolve \(n("resolve-failed-use-proxy"))
        proxy played \(n("proxy-ok")) stalled \(n("proxy-stall")) failed \(n("proxy-fail"))
        play starts \(ps.ok) ok / \(ps.fail) fail (\(rate)) | first audio \(avg) avg
        VR: \(d.string(forKey: "pb.resolve.VR") ?? "-")
        VISION: \(d.string(forKey: "pb.resolve.VISION") ?? "-")
        last: \(d.string(forKey: "pb.last") ?? "-")
        """
    }
}
