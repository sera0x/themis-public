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

/// On-device proof of how playback started, no Mac needed. Shown in
/// Settings > Playback route.
enum PlaybackDiag {
    private static let d = UserDefaults.standard
    private static let counters = ["phone-first-start", "resolve-ok", "resolve-fail",
                                   "direct-ok", "direct-fail", "resolve-failed-use-proxy",
                                   // build 169 resolve diag
                                   "won-vision", "won-remixpo", "won-tvsimply", "won-vr",
                                   "won-remixsigned", "signed-attempted", "signed-won",
                                   "signed-refused", "ciphered", "visitor-rotated",
                                   // build 170 cipher/n + alt-copy diag
                                   "ciphered-seen", "cipher-solved", "cipher-failed",
                                   "n-solved", "altcopy-used",
                                   // build 169 animated-art diag
                                   "anim-found", "anim-fetched", "anim-swapped",
                                   "anim-still-gate", "anim-still-nocover",
                                   "anim-still-fetchfail", "anim-still-videopending",
                                   "anim-still-oneshape", "anim-still-nourl",
                                   "anim-inapp-fallback"]

    static func bump(_ k: String) { d.set(d.integer(forKey: "pb.\(k)") + 1, forKey: "pb.\(k)") }
    static func set(_ k: String, _ v: Int) { d.set(v, forKey: "pb.\(k)") }
    static func note(_ s: String) { NSLog("THEMIS playback: %@", s); d.set(s, forKey: "pb.last") }
    static func noteResolve(_ tag: String, _ s: String) {
        NSLog("THEMIS resolve %@: %@", tag, s)
        d.set(s, forKey: "pb.resolve.\(tag)")
    }

    static func reset() {
        for k in counters { d.removeObject(forKey: "pb.\(k)") }
        for k in ["pb.last", "pb.resolve.VR", "pb.resolve.VISION", "pb.resolve.REMIXPO",
                  "pb.resolve.TVSIMPLY", "pb.resolve.REMIXSIGNED", "pb.resolve-ms-last",
                  "pb.resolve.CIPHER", "pb.resolve.ALT"] {
            d.removeObject(forKey: k)
        }
    }

    static var summary: String {
        func n(_ k: String) -> Int { d.integer(forKey: "pb.\(k)") }
        return """
        phone starts \(n("phone-first-start")) | resolved \(n("resolve-ok")) failed \(n("resolve-fail")) | \
        direct played \(n("direct-ok")) failed \(n("direct-fail")) | proxy after failed resolve \(n("resolve-failed-use-proxy"))
        VR: \(d.string(forKey: "pb.resolve.VR") ?? "-")
        VISION: \(d.string(forKey: "pb.resolve.VISION") ?? "-")
        tiers won VISION \(n("won-vision")) REMIXPO \(n("won-remixpo")) TVSIMPLY \(n("won-tvsimply")) VR \(n("won-vr")) REMIXSIGNED \(n("won-remixsigned"))
        signed attempted \(n("signed-attempted")) won \(n("signed-won")) refused \(n("signed-refused")) | ciphered \(n("ciphered")) | visitor rotated \(n("visitor-rotated")) | last resolve \(n("resolve-ms-last")) ms
        REMIXSIGNED: \(d.string(forKey: "pb.resolve.REMIXSIGNED") ?? "-")
        cipher seen \(n("ciphered-seen")) solved \(n("cipher-solved")) failed \(n("cipher-failed")) | n-solved \(n("n-solved")) | altcopy used \(n("altcopy-used"))
        CIPHER: \(d.string(forKey: "pb.resolve.CIPHER") ?? "-")
        ALT: \(d.string(forKey: "pb.resolve.ALT") ?? "-")
        animated found \(n("anim-found")) fetched \(n("anim-fetched")) swapped \(n("anim-swapped")) inapp-fallback \(n("anim-inapp-fallback")) | still gate \(n("anim-still-gate")) nocover \(n("anim-still-nocover")) fetchfail \(n("anim-still-fetchfail")) videopending \(n("anim-still-videopending")) oneshape \(n("anim-still-oneshape"))
        ANIM: \(d.string(forKey: "pb.resolve.ANIM") ?? "-")
        last: \(d.string(forKey: "pb.last") ?? "-")
        """
    }
}
