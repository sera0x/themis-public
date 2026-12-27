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
        get {
            // Bundle 187: the Settings switch was removed in
            // build164, so a stale persisted OFF has no UI to
            // undo it and strands playback + Discover preview
            // on the bot-walled server proxy (only downloads
            // play in a wave, Excel Dec 27). Device-first with
            // proxy fallback is the shipped contract: default
            // ON wins, the stale OFF is dropped.
            if UserDefaults.standard.object(forKey: key) as? Bool == false {
                UserDefaults.standard.removeObject(forKey: key)
            }
            return true
        }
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
                                   "anim-inapp-fallback",
                                   // build 172 animated determinism
                                   "anim-reused", "anim-cache-hit",
                                   "anim-fetch-dedupe", "anim-still-blocked-known",
                                   "anim-gate-moving", "anim-gate-systemlow",
                                   "anim-gate-applow", "anim-gate-datasaver",
                                   "anim-tall-first", "anim-still-first",
                                   "anim-still-failed",
                                   // build 172 cold deadline owner
                                   "cold-started", "cold-watchdog",
                                   "cold-recover", "cold-deadline",
                                   "cold-yielded", "cold-cancelled-loser",
                                   // bundle 188 resolver diag
                                   "pot-mint-ok", "pot-mint-fail",
                                   "pot-breaker-skip", "negcache-hit",
                                   "signed-breaker-skip",
                                   // build 172 end watchdog
                                   "end-watchdog", "end-advance",
                                   "end-guard-cleared",
                                   // build 172 resume position
                                   "resume-restored", "resume-seek-landed",
                                   "resume-seek-timeout", "resume-position-saved",
                                   // bundle 190 direct-first + diag upload
                                   "proxy-botwall", "proxy-install-blocked-botwall",
                                   "fresh-tap-direct", "cached-direct-install",
                                   "altcopy-early", "diag-upload-ok",
                                   "diag-upload-fail"]

    static func bump(_ k: String) { d.set(d.integer(forKey: "pb.\(k)") + 1, forKey: "pb.\(k)") }

    /// Bundle190 direct-first: a proxy 502/503 marks the server
    /// bot-wall for 10 minutes. While it is active no proxy item
    /// is installed at all -- fresh taps resolve direct on the
    /// phone, and the proxy returns only after a direct failure
    /// outside the wave (or once the wave window lapses).
    static func markProxyBotWall() {
        d.set(Date().timeIntervalSince1970, forKey: "pb.proxy-botwall-at")
        bump("proxy-botwall")
        maybeUpload()
    }
    static var proxyBotWallActive: Bool {
        let at = d.double(forKey: "pb.proxy-botwall-at")
        return at > 0 && Date().timeIntervalSince1970 - at < 600
    }

    /// Counts-only snapshot for upload: counter name -> count,
    /// plus resolve-ms-last. No track ids, titles, handles,
    /// device ids or free-text notes ever leave the phone.
    static var countersSnapshot: [String: Int] {
        var out: [String: Int] = [:]
        for k in counters { out[k] = d.integer(forKey: "pb.\(k)") }
        out["resolve-ms-last"] = d.integer(forKey: "pb.resolve-ms-last")
        return out
    }

    /// Bundle190: upload diag counters to the server endpoint
    /// (POST /diag/playback, additive) at most every 6 hours and
    /// only when a counter moved. Fire-and-forget: a missing or
    /// failing endpoint never affects playback, and the attempt
    /// is itself counted so the next upload shows it.
    static func maybeUpload() {
        let now = Date().timeIntervalSince1970
        let last = d.double(forKey: "pb.diag-upload-at")
        guard now - last > 6 * 3600 else { return }
        let snapshot = countersSnapshot
        let fingerprint = snapshot.keys.sorted()
            .map { "\($0)=\(snapshot[$0] ?? 0)" }.joined(separator: ",")
        guard fingerprint != d.string(forKey: "pb.diag-upload-fingerprint")
        else { return }
        d.set(now, forKey: "pb.diag-upload-at")
        d.set(fingerprint, forKey: "pb.diag-upload-fingerprint")
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        API.shared.uploadPlaybackDiag(counters: snapshot, build: build) { ok in
            bump(ok ? "diag-upload-ok" : "diag-upload-fail")
            if !ok {
                // Retry next trigger, not in 6 hours: clear the
                // fingerprint so the same counts can go again.
                d.removeObject(forKey: "pb.diag-upload-fingerprint")
                d.set(now - 6 * 3600 + 900, forKey: "pb.diag-upload-at")
            }
        }
    }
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
                  "pb.resolve.CIPHER", "pb.resolve.ALT", "pb.resolve.ANIM",
                  "pb.resolve.POT", "pb.resolve.PROBE", "pb.resolve.IDENTITY",
                  "pb.resolve.VISITOR",
                  "pb.cold-start-ms", "pb.claim-age-ms",
                  "pb.end-item-duration-ms", "pb.end-queue-count",
                  "pb.resume-ms", "pb.resume-position-ms"] {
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
        POT: \(d.string(forKey: "pb.resolve.POT") ?? "-") | mint ok \(n("pot-mint-ok")) fail \(n("pot-mint-fail")) breaker-skip \(n("pot-breaker-skip")) | negcache-hit \(n("negcache-hit")) signed-breaker-skip \(n("signed-breaker-skip"))
        cipher seen \(n("ciphered-seen")) solved \(n("cipher-solved")) failed \(n("cipher-failed")) | n-solved \(n("n-solved")) | altcopy used \(n("altcopy-used"))
        CIPHER: \(d.string(forKey: "pb.resolve.CIPHER") ?? "-")
        ALT: \(d.string(forKey: "pb.resolve.ALT") ?? "-")
        animated found \(n("anim-found")) fetched \(n("anim-fetched")) swapped \(n("anim-swapped")) inapp-fallback \(n("anim-inapp-fallback")) | still gate \(n("anim-still-gate")) nocover \(n("anim-still-nocover")) fetchfail \(n("anim-still-fetchfail")) videopending \(n("anim-still-videopending")) oneshape \(n("anim-still-oneshape"))
        ANIM: \(d.string(forKey: "pb.resolve.ANIM") ?? "-")
        anim reused \(n("anim-reused")) cache-hit \(n("anim-cache-hit")) fetch-dedupe \(n("anim-fetch-dedupe")) still-blocked-known \(n("anim-still-blocked-known")) tall-first \(n("anim-tall-first")) still-first \(n("anim-still-first")) still-failed \(n("anim-still-failed")) | gate moving \(n("anim-gate-moving")) systemlow \(n("anim-gate-systemlow")) applow \(n("anim-gate-applow")) datasaver \(n("anim-gate-datasaver"))
        cold started \(n("cold-started")) last \(n("cold-start-ms")) ms | watchdog \(n("cold-watchdog")) recover \(n("cold-recover")) deadline-skip \(n("cold-deadline")) yielded \(n("cold-yielded")) cancelled-loser \(n("cold-cancelled-loser")) claim-age \(n("claim-age-ms")) ms
        end watchdog \(n("end-watchdog")) advance \(n("end-advance")) guard-cleared \(n("end-guard-cleared")) | item-duration \(n("end-item-duration-ms")) ms queue \(n("end-queue-count"))
        resume restored \(n("resume-restored")) seek-landed \(n("resume-seek-landed")) seek-timeout \(n("resume-seek-timeout")) position-saved \(n("resume-position-saved")) | resume \(n("resume-ms")) ms at \(n("resume-position-ms")) ms
        direct-first botwall \(n("proxy-botwall")) blocked-proxy-installs \(n("proxy-install-blocked-botwall")) fresh-tap-direct \(n("fresh-tap-direct")) cached-direct \(n("cached-direct-install")) altcopy-early \(n("altcopy-early")) | diag upload ok \(n("diag-upload-ok")) fail \(n("diag-upload-fail"))
        last: \(d.string(forKey: "pb.last") ?? "-")
        """
    }
}
