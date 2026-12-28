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
/// Build 165 order (SimpMusic pattern, patterns only): VISIONOS
/// anonymous first on the phone with the persistent guest visitor
/// id, then WEB_REMIX with a BotGuard PO token, then
/// TVHTML5_SIMPLY, and ANDROID_VR demoted to last -- sequential,
/// never a race it can win (a VR URL that probes ok then dies
/// mid-track was the stuck-at-0:00 class). Plain clients send no
/// web cookie / SAPISIDHASH / AuthUser / Origin. Every candidate
/// is probed near the END of the stream before it is handed to
/// AVPlayer. All four failing returns nil and the caller uses
/// the server proxy exactly once, then honest retry/skip -- not
/// infinite loading. Never hands AVPlayer a raw signatureCipher
/// URL: build 170 solves cipher/n on the WEB_REMIX tiers via
/// CipherSolver (player-JS extraction; clean cipher-failed
/// fallthrough when extraction misses, e.g. the modern
/// string-table-obfuscated player), and after the signed tier an
/// alternate-copy search can win as tier+ALT.
///
/// Bundle 188 (build187 diag: tiers won VISION 400, every other
/// tier 0; signed 40 attempted / 0 won; last resolve 24-32 s):
/// VISION is the only tier that ever wins, so the chain is now
/// a hedged plain race (VISION at t=0, VR hedged in after a
/// short head start, first tail-probe pass wins) inside a HARD
/// total budget -- signed/alt no longer add +10 s +10 s past
/// it. TVHTML5_SIMPLY is dropped: without a PO token it answers
/// UNPLAYABLE "page needs to be reloaded" (VM-proven Dec 27),
/// same as WEB_REMIX without a token, so it only burned budget.
/// REMIXPO/signed run only with a cached session token or a
/// short capped mint, behind mint/signed circuit breakers;
/// alternate-copy search starts in parallel with those tiers
/// instead of after them. See playback.md (bundle188 prep).
enum OnDeviceResolver {
    /// The headers the player must send when it fetches this URL.
    struct Resolved {
        var url: URL
        let headers: [String: String]
        // (build 64, ShadeTube lane) The video's own title/length from
        // videoDetails, so callers can reject wrong-version uploads
        // (live/remix/16-minute compilation) before they play.
        var title: String = ""
        var author: String = ""
        var durationSec: Int = 0
        /// Chosen AAC rendition, for the playback diag / kbps proof:
        /// 139 ~48 kbps (low), 140 ~128 kbps (high), 141 ~256 kbps.
        var itag: Int = 0
        var bitrateKbps: Int = 0
        /// Which tier won (VISION/REMIXPO/TVSIMPLY/VR/REMIXSIGNED),
        /// for the diag counters.
        var tier: String = ""
    }

    /// WEB_REMIX client version, refreshed build 169 from yt-dlp's
    /// client table (web_music 1.20260114.03.00; was the stale
    /// 1.20250101.01.00). Phone-proven 0 until Excel tests.
    private static let webRemixVersion = "1.20260114.03.00"
    private static let musicOrigin = "https://music.youtube.com"

    private static let vrVersion = "1.65.10"
    private static let vrUA = "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"
    private static let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15"
    // Bundle194: SimpMusic/PipePipe VISIONOS shapes (patterns
    // only, own code). PipePipe: 1.02 / RealityDevice14,1 /
    // 25.6.0.23O471, UA country empty, gl GB, googleapis host,
    // fresh visitor_id per request. BravePipe: 1.04 /
    // RealityDevice17,1 / 26.6.0.23O770, UA "; GB)", www host.
    private static let visionPipeVersion = "1.02"
    private static let visionPipeUA = "com.google.visionos.youtube/1.02(RealityDevice14,1; U; CPU visionOS 25_6_0 like Mac OS X; )"
    private static let visionBraveVersion = "1.04"
    private static let visionBraveUA = "com.google.visionos.youtube/1.04(RealityDevice17,1; U; CPU visionOS 26_6_0 like Mac OS X; GB)"

    // 1.17dr: the resolve used to wait for a full YouTube watch page (a
    // megabyte on 3G, 15 s timeout) BEFORE the small player request, then
    // try the two clients one after the other. Now: no watch page on the
    // fast path, both clients race, results are cached until their own
    // expiry, and callers share one request per track (seven call sites
    // in Player ask for the same videoId).
    private static let state = NSLock()
    private static var cache: [String: (resolved: Resolved, expires: Date)] = [:]
    private static var inflight: [String: Task<Resolved?, Never>] = [:]
    private static var visitorData: String? = UserDefaults.standard.string(forKey: "odr.visitorData.194")
    /// Last videoDetails seen per videoId (any attempt, even a
    /// refused one): alternate-copy fallback title/artist/duration
    /// when the caller did not pass them (build 170).
    private static var lastKnown: [String: (title: String, author: String, durationSec: Int)] = [:]
    /// Bundle 188 negative cache: a videoId that just failed the
    /// whole chain is not re-run through 20 s of tiers by every
    /// prefetch/retry caller for 45 s. evict() (Player's cold
    /// recover) clears it, so an explicit recover still retries.
    private static var negativeCache: [String: Date] = [:]
    /// Consecutive LOGIN_REQUIRED count + last visitor rotation,
    /// and the signed-tier circuit breaker (40 attempted / 0 won
    /// in build187: stop hammering a refusing signed session).
    private static var loginRequiredStreak = 0
    private static var lastVisitorRotate = Date.distantPast
    private static var signedRefusalStreak = 0
    private static var signedSkipUntil = Date.distantPast

    /// `title`/`artist`/`durationSec` (build 170, optional): the
    /// catalogue track identity for the alternate-copy fallback
    /// after every tier refuses this upload. Empty = alt-copy can
    /// still use lastKnown videoDetails, else it is skipped.
    /// Inflight dedupe is still videoId|quality: the first caller
    /// wins, so Player's main call sites pass the track identity.
    static func resolve(videoId: String, quality: String, budget: TimeInterval = 20,
                        title: String = "", artist: String = "",
                        durationSec: Int = 0) async -> Resolved? {
        let key = videoId + "|" + quality
        let task: Task<Resolved?, Never> = state.withLock {
            if let until = negativeCache[key], until > Date() {
                PlaybackDiag.bump("negcache-hit")
                return Task<Resolved?, Never> { nil }
            }
            if let hit = cache[key], hit.expires > Date() {
                let value: Resolved? = hit.resolved
                return Task<Resolved?, Never> { value }
            }
            if let running = inflight[key] { return running }
            let started = Task<Resolved?, Never> { await resolveUncached(videoId: videoId, quality: quality, budget: budget, title: title, artist: artist, durationSec: durationSec) }
            inflight[key] = started
            return started
        }
        let result = await task.value
        state.withLock {
            inflight[key] = nil
            if let r = result {
                cache[key] = (r, expiry(of: r.url))
                negativeCache[key] = nil
            } else if (negativeCache[key] ?? .distantPast) <= Date() {
                // Non-sliding: a negcache hit must not extend
                // its own expiry, or prefetch polling would
                // keep a song dead forever.
                negativeCache[key] = Date().addingTimeInterval(45)
            }
        }
        return result
    }

    /// Drop the cached URL for a track (Android evict parity).
    /// A cached googlevideo URL is IP-bound and shared with
    /// playback: after an IP change (3G/VPN) or a refused/stalling
    /// download transfer, every retry re-used the same dead URL
    /// until its hours-long expiry, so downloads failed 3x and
    /// landed Failed while the song played from the loaded asset
    /// (Oasis, 2026-12-19). Evicting forces a fresh resolve --
    /// new cpn/session, bound to the current IP -- on retry.
    /// Muted Discover video layer (build 144): same anonymous
    /// plain-client player request, video/mp4 pick instead of
    /// audio -- itag 133 (240p video-only) preferred, else the
    /// lowest video/mp4 at/under 360p. Never itag 18 (muxed:
    /// duplicates audio bytes), never WebM/VP9 (AVPlayer cannot
    /// play it), never ciphered. Cached "videoId|video-low";
    /// nil = cover stays, silently.
    static func resolveVideoLow(videoId: String) async -> Resolved? {
        await resolve(videoId: videoId, quality: "video-low")
    }

    static func evict(videoId: String, quality: String) {
        state.withLock {
            cache[videoId + "|" + quality] = nil
            negativeCache[videoId + "|" + quality] = nil
        }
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
    static func search(query: String, limit: Int = 10, timeout: TimeInterval = 12) async -> [Track] {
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
        request.timeoutInterval = timeout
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

    private static func resolveUncached(videoId: String, quality: String, budget: TimeInterval, title: String, artist: String, durationSec: Int) async -> Resolved? {
        // -133 sentinel: the video-low pick (see attempt).
        let wantItag = quality == "video-low" ? -133
            : (quality == "low" ? 139 : 140)
        let started = Date()
        // Bundle 188 HARD total budget. Build187: budget (20 s)
        // for the anonymous chain, then +10 s signed, then
        // +10 s alt-copy = 24-32 s last resolves in Excel's
        // diag, past Player's 25 s cold-recover point and into
        // its 35 s skip deadline, so late wins landed after the
        // skip. Every stage now shares `budget`; stage deadlines
        // are caps, not waits -- a fast refusal moves on at once.
        //   plain hedge  VISION t=0, VR hedged +2 s   <= 50%
        //   REMIXPO      cached token / capped mint   <= 65%
        //   REMIXSIGNED  breaker-gated, capped mint   <= 82%
        //   alt-copy     search prefetched in parallel, rest
        // Small budgets (cold recover <= 12 s) skip REMIXPO /
        // signed unless a session token is already cached, and
        // give the time to plain + alt-copy instead.
        let deadline = started.addingTimeInterval(budget)
        func stage(_ fraction: Double, _ cap: TimeInterval) -> Date {
            min(deadline, started.addingTimeInterval(min(cap, budget * fraction)))
        }
        // Bundle190 alt-copy earlier: the alternate-copy SEARCH
        // starts at t=0 in parallel with the plain hedge (it is a
        // cheap catalogue search, not a tier), so candidates are
        // already in hand when the primary refuses instead of the
        // search only beginning after the plain tiers fail.
        var altSearch: Task<[Track], Never>? = nil
        if wantItag != -133 {
            let known = state.withLock { lastKnown[videoId] }
            let altTitle = title.isEmpty ? (known?.title ?? "") : title
            let altArtist = artist.isEmpty ? (known?.author ?? "") : artist
            let altDuration = durationSec > 0 ? durationSec : (known?.durationSec ?? 0)
            if !altTitle.isEmpty, altDuration > 0 {
                altSearch = Task {
                    await altCandidates(originalId: videoId, title: altTitle,
                                        artist: altArtist, durationSec: altDuration)
                }
            }
        }
        prewarmPoToken()
        // Bundle194 WEB_REMIX supplement (SimpMusic pattern):
        // signed-in WEB_REMIX runs in parallel with the plain
        // VISIONOS hedge and its formats are scanned first --
        // a signed win (141) is preferred over a plain win.
        var supplement: Task<Resolved?, Never>? = nil
        if wantItag != -133, budget >= 12 {
            let supDeadline = stage(0.82, 16.5)
            supplement = Task {
                await signedAttempt(videoId: videoId, wantItag: wantItag,
                                    deadline: supDeadline, allowMint: true)
            }
        }
        var result = await plainHedge(videoId: videoId, wantItag: wantItag,
                                     deadline: stage(0.5, 10))
        var supplementSettled = supplement == nil
        if let supplement {
            if result == nil {
                // Plain refused: brief wait for the supplement,
                // then cancel so REMIXPO/alt keep their budget.
                let sup = await withTaskGroup(of: Resolved?.self) { group in
                    group.addTask { await supplement.value }
                    group.addTask {
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                        return nil
                    }
                    let first = await group.next() ?? nil
                    group.cancelAll()
                    return first
                }
                if let sup { result = sup; supplementSettled = true }
                else { supplement.cancel() }
            } else if result!.itag < 141 {
                // Brief grace for a higher signed rendition;
                // never hold a playable plain URL hostage.
                let grace = await withTaskGroup(of: Resolved?.self) { group in
                    group.addTask { await supplement.value }
                    group.addTask {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        return nil
                    }
                    let first = await group.next() ?? nil
                    group.cancelAll()
                    return first
                }
                if let grace, grace.itag > result!.itag { result = grace }
                supplement.cancel()
            } else {
                supplement.cancel()
            }
        }
        if result != nil {
            altSearch?.cancel()
            // Warm the session PO token in the background (once
            // per visitor, breaker-gated) so a later refusal
            // finds REMIXPO/signed ready instead of paying a
            // mint inside that song's budget. Fire and forget:
            // playback never waits on it.
            prewarmPoToken()
        }
        // (Alt search already running since t=0, bundle190.)
        if result == nil, wantItag != -133, deadline.timeIntervalSinceNow > 4 {
            result = await remixPoAttempt(videoId: videoId, wantItag: wantItag,
                                         deadline: stage(0.65, 13),
                                         allowMint: budget >= 12)
        }
        // Build 177 wrong-song gate (unchanged): a primary winner
        // whose own title is a different song is refused here so
        // alt-copy/proxy for the real track runs instead.
        if let r = result, wantItag != -133, !title.isEmpty,
           !identityAccept(resolvedTitle: r.title, title: title) {
            PlaybackDiag.bump("wrong-audio-blocked")
            PlaybackDiag.noteResolve("IDENTITY",
                "rejected \(videoId) resolved as '\(r.title)' for '\(title)'")
            result = nil
        }
        // Bundle190 alt-copy earlier: alt stage runs BEFORE the
        // signed tier (signed attempted 40 / won 0 in build187 diag;
        // it was eating the budget alt-copy needed). Signed is now
        // the last resort inside the same hard deadline.
        if result == nil, wantItag != -133, let altSearch,
           deadline.timeIntervalSinceNow > 3 {
            PlaybackDiag.bump("altcopy-early")
            let known = state.withLock { lastKnown[videoId] }
            let altDuration = durationSec > 0 ? durationSec : (known?.durationSec ?? 0)
            let candidates = await altSearch.value
            result = await altCopy(originalId: videoId, wantItag: wantItag,
                                   candidates: candidates,
                                   durationSec: altDuration, deadline: stage(0.82, 16.5))
        } else {
            altSearch?.cancel()
        }
        if result == nil, wantItag != -133, !supplementSettled,
           deadline.timeIntervalSinceNow > 4 {
            result = await signedAttempt(videoId: videoId, wantItag: wantItag,
                                         deadline: deadline,
                                         allowMint: budget >= 12)
            if let r = result, !title.isEmpty,
               !identityAccept(resolvedTitle: r.title, title: title) {
                PlaybackDiag.bump("wrong-audio-blocked")
                PlaybackDiag.noteResolve("IDENTITY",
                    "rejected \(videoId) signed-resolved as '\(r.title)' for '\(title)'")
                result = nil
            }
        }
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        PlaybackDiag.set("resolve-ms-last", ms)
        if let r = result {
            PlaybackDiag.bump("resolve-ok")
            if !r.tier.isEmpty { PlaybackDiag.bump("won-" + r.tier.replacingOccurrences(of: "+ALT", with: "").lowercased()) }
            PlaybackDiag.note("resolved \(videoId) via \(r.tier) in \(ms) ms")
        } else {
            PlaybackDiag.bump("resolve-fail")
            PlaybackDiag.note("resolve failed for \(videoId) after \(ms) ms")
        }
        return result
    }

    /// Background session-token warm-up (bundle 188). No-op when
    /// a token is cached, the mint breaker is open, or there is
    /// no visitor id to bind to. Never blocks the caller.
    private static func prewarmPoToken() {
        guard let vd = state.withLock({ visitorData }) else { return }
        Task { @MainActor in
            _ = await PoTokenProvider.shared.token(
                for: "", clientName: "WEB_REMIX",
                clientVersion: webRemixVersion, binding: vd,
                visitorData: vd, timeout: 12, background: true)
        }
    }

    /// The clients. Build165 order was sequential VISION ->
    /// REMIXPO -> TVSIMPLY -> VR; bundle 188 hedges the two
    /// plain clients and drops TVSIMPLY (dead without a PO
    /// token, see header). tvSimply stays in the enum only so
    /// old diag keys/counters keep their meaning.
    enum Client { case visionPipe, visionBrave, webRemixPo, tvSimply, androidVR, webRemixSigned }

    /// One tier end to end: player request + tail probe. A
    /// probe refusal (403/404/410 -- the VR class in build187:
    /// "VR ok itag139" yet won 0) retries ONCE with the other
    /// AAC rendition excluded-pick before the tier is given up,
    /// inside the same deadline.
    private static func tierAttempt(videoId: String, wantItag: Int,
                                    client: Client, deadline: Date,
                                    allowMint: Bool = true) async -> Resolved? {
        guard deadline.timeIntervalSinceNow > 1.5,
              let first = await attempt(videoId: videoId, wantItag: wantItag,
                                        client: client, deadline: deadline,
                                        allowMint: allowMint) else { return nil }
        switch await probe(first, deadline: deadline) {
        case .pass:
            return first
        case .refused:
            // Bundle192: plain-tier stream URLs can need the
            // session PO token as pot= too (Who Said: VISION/VR
            // player ok, probe refused 140+139). Append the
            // CACHED session token only (timeout 0: no fresh
            // setup on this path; prewarm keeps it ready) and
            // re-probe ONCE before the other-rendition retry.
            if client == .visionPipe || client == .visionBrave || client == .androidVR,
               !Task.isCancelled, deadline.timeIntervalSinceNow > 3,
               let withPot = await appendingCachedSessionPot(first, deadline: deadline),
               await probe(withPot, deadline: deadline) == .pass {
                PlaybackDiag.bump("plain-pot-won")
                PlaybackDiag.noteResolve(first.tier,
                    "probe refused, cached session pot= re-probe passed itag \(first.itag)")
                return withPot
            }
            guard wantItag != -133, !Task.isCancelled,
                  deadline.timeIntervalSinceNow > 3,
                  let second = await attempt(videoId: videoId, wantItag: wantItag,
                                             client: client, deadline: deadline,
                                             allowMint: allowMint,
                                             excludeItag: first.itag),
                  second.itag != first.itag else { return nil }
            PlaybackDiag.noteResolve(first.tier,
                "probe refused itag \(first.itag), retrying itag \(second.itag)")
            return await probe(second, deadline: deadline) == .pass ? second : nil
        }
    }

    /// Bundle192: copy of `r` with the cached session token
    /// appended as pot=, or nil when no token is cached/minter
    /// not ready or the URL already carries pot=.
    private static func appendingCachedSessionPot(_ r: Resolved, deadline: Date) async -> Resolved? {
        guard let vd = state.withLock({ visitorData }) else { return nil }
        var comps = URLComponents(url: r.url, resolvingAgainstBaseURL: false)
        var items = comps?.queryItems ?? []
        guard !items.contains(where: { $0.name == "pot" }),
              let pot = await MainActor.run(body: { PoTokenProvider.shared })
                .token(for: "", clientName: "WEB_REMIX",
                       clientVersion: webRemixVersion, binding: vd,
                       visitorData: vd, timeout: min(6, max(0, deadline.timeIntervalSinceNow - 2))) else { return nil }
        items.append(URLQueryItem(name: "pot", value: pot))
        comps?.queryItems = items
        guard let url = comps?.url else { return nil }
        var copy = r
        copy.url = url
        return copy
    }

    /// Hedged plain race (bundle 188): VISION at t=0 -- it won
    /// 400/400 in build187 -- VR hedged in after a 2 s head
    /// start (or at once if VISION refuses fast, since the
    /// sleeping hedge is the only wait). First tail-probe pass
    /// wins and cancels the loser; VISION keeps its preference
    /// through the head start, and a VR URL still has to pass
    /// the same tail probe that kept bad VR URLs out before.
    private static func plainHedge(videoId: String, wantItag: Int,
                                   deadline: Date) async -> Resolved? {
        let hedgeDelay = min(2.0, max(0.5, deadline.timeIntervalSinceNow / 4))
        // VR starts at hedgeDelay, or at once if VISION already
        // refused (a fast LOGIN_REQUIRED must not wait out the
        // head start).
        final class Flag: @unchecked Sendable {
            private let lock = NSLock(); private var value = false
            func set() { lock.withLock { value = true } }
            var isSet: Bool { lock.withLock { value } }
        }
        let visionDone = Flag()
        return await withTaskGroup(of: Resolved?.self) { group in
            group.addTask {
                let r = await tierAttempt(videoId: videoId, wantItag: wantItag,
                                          client: .visionPipe, deadline: deadline)
                visionDone.set()
                return r
            }
            group.addTask {
                let until = Date().addingTimeInterval(hedgeDelay)
                while Date() < until, !visionDone.isSet, !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                if Task.isCancelled { return nil }
                let r = await tierAttempt(videoId: videoId, wantItag: wantItag,
                                          client: .visionBrave, deadline: deadline)
                visionDone.set()
                return r
            }
            group.addTask {
                let until = Date().addingTimeInterval(hedgeDelay * 2)
                while Date() < until, !visionDone.isSet, !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                if Task.isCancelled { return nil }
                return await tierAttempt(videoId: videoId, wantItag: wantItag,
                                         client: .androidVR, deadline: deadline)
            }
            for await result in group {
                if let result {
                    group.cancelAll()
                    return result
                }
            }
            return nil
        }
    }

    /// REMIXPO (bundle 188): session-bound token only. The old
    /// videoId-bound mint was per-song, never cacheable, and
    /// could eat the whole chain budget (mint timeout was
    /// deadline-3). Now: cached session token, or one mint
    /// capped inside this stage, behind the provider's mint
    /// breaker. No visitor id = skip, zero wait.
    private static func remixPoAttempt(videoId: String, wantItag: Int,
                                       deadline: Date,
                                       allowMint: Bool) async -> Resolved? {
        guard state.withLock({ visitorData }) != nil else {
            PlaybackDiag.noteResolve("REMIXPO", "skipped: no visitorData to bind token")
            return nil
        }
        return await tierAttempt(videoId: videoId, wantItag: wantItag,
                                 client: .webRemixPo, deadline: deadline,
                                 allowMint: allowMint)
    }

    /// The one signed-in refused-tier attempt + its tail probe,
    /// with the diag counters. Returns nil when signed out
    /// (not counted as attempted), refused, ciphered, or the
    /// probe refuses the URL. Bundle 188 circuit breaker:
    /// 3 consecutive refusals (build187: 40 attempted, 0 won,
    /// 36 refused) skip the tier for an hour instead of
    /// spending budget -- and account goodwill -- every song.
    /// (A mint failure also lands here as a refusal; the
    /// provider's own breaker usually opens first.)
    private static func signedAttempt(videoId: String, wantItag: Int,
                                      deadline: Date,
                                      allowMint: Bool = true) async -> Resolved? {
        let signedIn = await MainActor.run { YouTubeAuth.shared.isSignedIn }
        guard signedIn else {
            PlaybackDiag.noteResolve("REMIXSIGNED", "skipped: not signed in")
            return nil
        }
        if state.withLock({ signedSkipUntil }) > Date() {
            PlaybackDiag.bump("signed-breaker-skip")
            PlaybackDiag.noteResolve("REMIXSIGNED", "skipped: breaker open (repeated refusals)")
            return nil
        }
        PlaybackDiag.bump("signed-attempted")
        if let r = await tierAttempt(videoId: videoId, wantItag: wantItag,
                                     client: .webRemixSigned, deadline: deadline,
                                     allowMint: allowMint) {
            PlaybackDiag.bump("signed-won")
            state.withLock { signedRefusalStreak = 0 }
            return r
        }
        PlaybackDiag.bump("signed-refused")
        state.withLock {
            signedRefusalStreak += 1
            if signedRefusalStreak >= 3 {
                signedSkipUntil = Date().addingTimeInterval(600)
                signedRefusalStreak = 0
            }
        }
        return nil
    }

    /// Derivative/version markers (build 173, mirrors server
    /// _DERIVATIVE_RE). A candidate carrying a marker the original
    /// title does not carry is a different recording: live Athens
    /// Moody Orange is 3:17, identical to studio, so duration alone
    /// can never separate them -- title/artist/channel must.
    static let derivativeMarkers = ["live", "remix", "remixed", "sped",
        "slowed", "speed up", "nightcore", "daycore", "reverb", "cover",
        "covers", "karaoke", "instrumental", "acoustic", "unplugged",
        "stripped", "demo", "tribute", "mashup", "bootleg", "concert",
        "session", "performance", "extended", "pitched", "chopped",
        "8d audio", "remake", "lofi", "lo-fi"]
    static func hasDerivativeMarker(_ text: String, _ marker: String) -> Bool {
        text.range(of: "\\b" + marker.replacingOccurrences(of: " ", with: "\\s+")
                   + "\\b",
                   options: [.regularExpression, .caseInsensitive]) != nil
    }
    /// Strict same-recording gate for any alternate upload (build
    /// 173; Android altCopyAccept parity): duration within
    /// max(3s, 2%), EVERY original title token present, no new
    /// derivative marker, and the channel must be the artist,
    /// artist - Topic, or VEVO. Fan/concert/lyric channels with a
    /// clean title (the Moody Orange live slip class) never pass.
    static func altGateAccept(candidateTitle: String, candidateArtist: String,
                              candidateDurationSec: Int, title: String,
                              artist: String, durationSec: Int) -> Bool {
        guard candidateDurationSec > 0, durationSec > 0 else { return false }
        let tolerance = max(3, durationSec * 2 / 100)
        guard abs(candidateDurationSec - durationSec) <= tolerance else { return false }
        if derivativeMarkers.contains(where: {
            hasDerivativeMarker(candidateTitle, $0)
                && !hasDerivativeMarker(title, $0) }) { return false }
        func tokens(_ text: String) -> Set<String> {
            Set(text.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 2 })
        }
        let want = tokens(title)
        guard !want.isEmpty, want.isSubset(of: tokens(candidateTitle)) else {
            return false
        }
        let candChannel = candidateArtist.lowercased()
        let wantArtist = artist.lowercased()
            .replacingOccurrences(of: " - topic", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !wantArtist.isEmpty else { return false }
        return candChannel.contains(wantArtist)
            || candChannel.contains("vevo")
            || candidateTitle.lowercased().contains(wantArtist)
                && (candChannel.contains("topic") || candChannel.contains("vevo"))
    }
    /// Wrong-song gate (build 177, Dupe/Omo Ope): a resolved
    /// upload whose own title shares ZERO tokens with the track
    /// title is a different song, however close the duration
    /// (Dupe 2:43 catalogue vs Omo Ope same artist, ~same length:
    /// duration/author/marker checks all passed, title never
    /// checked on the primary/winner path). Zero-overlap only --
    /// subset would false-reject feat./version catalogue titles
    /// the upload title omits. Empty resolved title = unverifiable,
    /// allowed (catalogue id is the identity then). Derivative
    /// markers the track does not carry also reject (Moody class).
    static func identityAccept(resolvedTitle: String, title: String) -> Bool {
        guard !resolvedTitle.isEmpty, !title.isEmpty else { return true }
        if derivativeMarkers.contains(where: {
            hasDerivativeMarker(resolvedTitle, $0)
                && !hasDerivativeMarker(title, $0) }) { return false }
        func tokens(_ text: String) -> Set<String> {
            Set(text.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 2 })
        }
        let want = tokens(title)
        guard !want.isEmpty else { return true }
        return !want.isDisjoint(with: tokens(resolvedTitle))
    }
    /// Rank gate-passing alternates: Topic/official-audio first,
    /// then VEVO, then closest duration. Search order alone put a
    /// lyric/fan upload first for Moody Orange.
    static func altRank(candidateTitle: String, candidateArtist: String,
                        candidateDurationSec: Int, durationSec: Int) -> Int {
        let channel = candidateArtist.lowercased()
        let title = candidateTitle.lowercased()
        var rank = abs(candidateDurationSec - durationSec) * 10
        if channel.contains("- topic") { rank -= 1000 }
        if title.contains("official audio") { rank -= 500 }
        if channel.contains("vevo") { rank -= 300 }
        return rank
    }

    /// Alternate-copy candidate search (build 170 gate, bundle
    /// 188 split out so the search runs in parallel with the
    /// remix/signed stages). Strict gate + ranking unchanged.
    private static func altCandidates(originalId: String, title: String,
                                      artist: String,
                                      durationSec: Int) async -> [Track] {
        let query = (artist.isEmpty || artist == "YouTube") ? title : title + " " + artist
        let candidates = await search(query: query, limit: 10, timeout: 4)
        let gated = candidates.filter { candidate in
            guard let candidateId = candidate.videoId, candidateId != originalId,
                  let candidateMs = candidate.durationMs else { return false }
            return altGateAccept(candidateTitle: candidate.title,
                                 candidateArtist: candidate.artist,
                                 candidateDurationSec: candidateMs / 1000,
                                 title: title, artist: artist,
                                 durationSec: durationSec)
        }.sorted {
            altRank(candidateTitle: $0.title, candidateArtist: $0.artist,
                    candidateDurationSec: ($0.durationMs ?? 0) / 1000,
                    durationSec: durationSec)
            < altRank(candidateTitle: $1.title, candidateArtist: $1.artist,
                      candidateDurationSec: ($1.durationMs ?? 0) / 1000,
                      durationSec: durationSec)
        }
        if gated.isEmpty {
            PlaybackDiag.noteResolve("ALT", "no gate-passing alternate for \(originalId) (\(candidates.count) candidates)")
        }
        return gated
    }

    /// Alternate-copy stage: up to 3 gate-passing candidates,
    /// plain hedge only (bundle 188: no signed tier per
    /// candidate -- it was 0-for-40 and ate the alt budget;
    /// a different upload usually answers the plain clients
    /// the original refused). Each candidate is capped so the
    /// first cannot eat the whole stage. No recursion.
    private static func altCopy(originalId: String, wantItag: Int,
                                candidates: [Track], durationSec: Int,
                                deadline: Date) async -> Resolved? {
        for candidate in candidates.prefix(3) {
            guard let candidateId = candidate.videoId,
                  deadline.timeIntervalSinceNow > 2.5 else { break }
            PlaybackDiag.noteResolve("ALT", "trying \(candidateId) for \(originalId): \(candidate.title)")
            let cap = min(deadline, Date().addingTimeInterval(
                max(3, deadline.timeIntervalSinceNow / 2)))
            guard var won = await plainHedge(videoId: candidateId,
                                             wantItag: wantItag,
                                             deadline: cap) else {
                PlaybackDiag.noteResolve("ALT", "alternate \(candidateId) refused too")
                continue
            }
            won.tier += "+ALT"
            PlaybackDiag.bump("altcopy-used")
            PlaybackDiag.noteResolve("ALT", "alternate \(candidateId) won via \(won.tier) for \(originalId)")
            return won
        }
        return nil
    }

    // MARK: - visitor data (fallback only)

    private static func fetchVisitorData(timeout: TimeInterval, forceReplace: Bool = false) async {
        guard let url = URL(string: "https://www.youtube.com/watch?v=aqz-KE-bpKQ&bpctr=9999999999&has_verified=1") else { return }
        var request = URLRequest(url: url)
        request.setValue(safariUA, forHTTPHeaderField: "User-Agent")
        request.setValue("PREF=hl=en&tz=UTC; SOCS=CAI", forHTTPHeaderField: "Cookie")
        request.timeoutInterval = timeout
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return }
        let body = String(data: data, encoding: .utf8) ?? ""
        if let vd = extract(body, after: "\"visitorData\":\"", until: "\"") {
            if forceReplace {
                state.withLock { visitorData = vd }
                UserDefaults.standard.set(vd, forKey: "odr.visitorData.194")
            } else {
                remember(vd)
            }
        }
    }

    /// Keep ONE stable guest visitor id (bundle 188). The old
    /// code overwrote it from every player response, churning
    /// the session the PO token is bound to and invalidating
    /// the token cache. Only fill an empty slot here; rotation
    /// below replaces it deliberately, on success only.
    private static func remember(_ vd: String) {
        guard !vd.isEmpty else { return }
        let filled: Bool = state.withLock {
            if visitorData == nil { visitorData = vd; return true }
            return false
        }
        if filled {
            UserDefaults.standard.set(vd, forKey: "odr.visitorData.194")
        }
    }

    /// LOGIN_REQUIRED handling (bundle 188). Build187 dropped
    /// the visitor id and fetched a watch page INSIDE the
    /// attempt deadline on the first LOGIN_REQUIRED -- eating
    /// budget and discarding the very visitor VISION had won
    /// 400 times with, so the next song started from an
    /// unknown session. Now: count the streak; only after 3
    /// consecutive LOGIN_REQUIRED (and at most every 10 min)
    /// rotate, in the BACKGROUND, replacing the id only when a
    /// fresh one actually arrives. The current attempt and
    /// deadline are never spent on it.
    private static func noteLoginRequired() {
        let shouldRotate: Bool = state.withLock {
            loginRequiredStreak += 1
            guard loginRequiredStreak >= 3,
                  Date().timeIntervalSince(lastVisitorRotate) > 600 else {
                return false
            }
            loginRequiredStreak = 0
            lastVisitorRotate = Date()
            return true
        }
        guard shouldRotate else { return }
        Task {
            let before = state.withLock { visitorData }
            await fetchVisitorData(timeout: 6, forceReplace: true)
            let after = state.withLock { visitorData }
            if after != nil, after != before {
                // Bundle192: minter + cached tokens are bound to
                // the old visitor -- clear, then prewarm the new.
                await MainActor.run { PoTokenProvider.shared.clear() }
                prewarmPoToken()
                PlaybackDiag.bump("visitor-rotated")
                PlaybackDiag.noteResolve("VISITOR", "rotated after LOGIN_REQUIRED streak")
            }
        }
    }

    private static func extract(_ text: String, after marker: String, until terminator: Character) -> String? {
        guard let start = text.range(of: marker)?.upperBound else { return nil }
        let rest = text[start...]
        guard let end = rest.firstIndex(of: terminator) else { return nil }
        let value = String(rest[..<end])
        return value.isEmpty ? nil : value
    }

    // MARK: - Player request

    /// Bundle194: fresh visitor id per VISIONOS request
    /// (PipePipe/BravePipe pattern), fetched from the same
    /// host the player call uses. Never persisted, never
    /// shared with the PO-token binding. Nil on any failure;
    /// caller falls back to the persistent visitor.
    private static func freshVisitorId(host: String, clientDict: [String: Any],
                                       ua: String, version: String,
                                       timeout: TimeInterval) async -> String? {
        guard timeout > 0.5,
              let url = URL(string: "https://\(host)/youtubei/v1/visitor_id?prettyPrint=false"),
              let data = try? JSONSerialization.data(
                withJSONObject: ["context": ["client": clientDict]]) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("101", forHTTPHeaderField: "X-Youtube-Client-Name")
        request.setValue(version, forHTTPHeaderField: "X-Youtube-Client-Version")
        request.setValue(ua, forHTTPHeaderField: "User-Agent")
        request.setValue("en-GB", forHTTPHeaderField: "Accept-Language")
        request.httpBody = data
        request.timeoutInterval = timeout
        guard let (payload, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let ctx = json["responseContext"] as? [String: Any],
              let vd = ctx["visitorData"] as? String, !vd.isEmpty else { return nil }
        return vd
    }

    private static func attempt(videoId: String, wantItag: Int, client kind: Client,
                                deadline: Date, allowMint: Bool = true,
                                excludeItag: Int = 0) async -> Resolved? {
        let tag: String
        let clientDict0: [String: Any]
        let uaOverride: String
        let nameOverride: String
        let versionOverride: String
        switch kind {
        case .visionPipe:
            tag = "VISIONPIPE"
            clientDict0 = [
                "clientName": "VISIONOS", "clientVersion": visionPipeVersion,
                "deviceMake": "Apple", "deviceModel": "RealityDevice14,1",
                "osName": "visionOS", "osVersion": "25.6.0.23O471",
                "hl": "en", "gl": "GB",
            ]
            uaOverride = visionPipeUA; nameOverride = "101"; versionOverride = visionPipeVersion
        case .visionBrave:
            tag = "VISIONBRAVE"
            clientDict0 = [
                "clientName": "VISIONOS", "clientVersion": visionBraveVersion,
                "deviceMake": "Apple", "deviceModel": "RealityDevice17,1",
                "osName": "visionOS", "osVersion": "26.6.0.23O770",
                "hl": "en-GB", "gl": "GB",
            ]
            uaOverride = visionBraveUA; nameOverride = "101"; versionOverride = visionBraveVersion
        case .webRemixPo:
            tag = "REMIXPO"
            clientDict0 = ["clientName": "WEB_REMIX", "clientVersion": webRemixVersion, "hl": "en", "gl": "US"]
            uaOverride = safariUA; nameOverride = "67"; versionOverride = webRemixVersion
        case .webRemixSigned:
            tag = "REMIXSIGNED"
            clientDict0 = ["clientName": "WEB_REMIX", "clientVersion": webRemixVersion, "hl": "en", "gl": "US"]
            uaOverride = safariUA; nameOverride = "67"; versionOverride = webRemixVersion
        case .tvSimply:
            tag = "TVSIMPLY"
            clientDict0 = ["clientName": "TVHTML5_SIMPLY", "clientVersion": "1.0", "hl": "en", "gl": "US"]
            uaOverride = "Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version"
            nameOverride = "75"; versionOverride = "1.0"
        case .androidVR:
            tag = "VR"
            clientDict0 = [
                "clientName": "ANDROID_VR", "clientVersion": vrVersion,
                "deviceMake": "Oculus", "deviceModel": "Quest 3",
                "osName": "Android", "osVersion": "12L", "androidSdkVersion": 32,
                "hl": "en", "gl": "US",
            ]
            uaOverride = vrUA; nameOverride = "28"; versionOverride = vrVersion
        }
        let isVision = kind == .visionPipe || kind == .visionBrave
        let visionHost = kind == .visionPipe
            ? "youtubei.googleapis.com" : "www.youtube.com"
        var vd = state.withLock { visitorData }
        if isVision {
            // Fresh visitor per request; persistent only as
            // fallback when the visitor_id fetch fails.
            let fresh = await freshVisitorId(
                host: visionHost, clientDict: clientDict0, ua: uaOverride,
                version: versionOverride,
                timeout: min(3, max(0, deadline.timeIntervalSinceNow - 3)))
            if let fresh {
                vd = fresh
                PlaybackDiag.bump("vision-fresh-visitor")
            }
        }
        var clientDict = clientDict0
        if let vd { clientDict["visitorData"] = vd }
        let cpn = String((0..<16).map { _ in
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_".randomElement()!
        })
        var body: [String: Any] = [
            "videoId": videoId,
            "cpn": cpn,
            "context": ["client": clientDict],
            "playbackContext": ["contentPlaybackContext": [
                "html5Preference": "HTML5_PREF_WANTS",
            ]],
            "racyCheckOk": true,
            "contentCheckOk": true,
        ]
        var gvsPoToken: String? = nil
        if kind == .webRemixPo || kind == .webRemixSigned {
            // Bundle 188: BOTH remix tiers use the SESSION-bound
            // token (visitorData; no dataSyncId is stored). The
            // old REMIXPO videoId-bound mint was per-song and
            // uncacheable, and its timeout (deadline-3) let one
            // mint eat the whole chain. Now the token is cached
            // across songs (prewarmed in background), a mint is
            // capped at 4 s inside the stage, small budgets use
            // cache only, and the provider breaker skips a
            // repeatedly failing mint at once. The same token
            // rides serviceIntegrityDimensions and pot= (GVS).
            guard let vd else {
                PlaybackDiag.noteResolve(tag, "skipped: no visitorData to bind poToken")
                return nil
            }
            let mintTimeout = allowMint
                ? min(8, max(0.5, deadline.timeIntervalSinceNow - 2.5))
                : 0
            guard let po = await MainActor.run(body: { PoTokenProvider.shared })
                .token(for: videoId, clientName: "WEB_REMIX",
                       clientVersion: webRemixVersion, binding: vd,
                       visitorData: vd, timeout: mintTimeout) else {
                PlaybackDiag.noteResolve(tag, allowMint
                    ? "poToken mint failed (see POT diag)"
                    : "poToken not cached, mint skipped on small budget")
                return nil
            }
            body["serviceIntegrityDimensions"] = ["poToken": po]
            gvsPoToken = po
        }
        // Signed tier speaks to the Music host its Origin claims;
        // anonymous tiers keep the www host, unchanged.
        let host = kind == .webRemixSigned ? "music.youtube.com" : visionHost
        let playerQuery = isVision
            ? "prettyPrint=false&t=\(cpn)&id=\(videoId)" : "prettyPrint=false"
        guard let url = URL(string: "https://\(host)/youtubei/v1/player?\(playerQuery)"),
              let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(nameOverride, forHTTPHeaderField: "X-Youtube-Client-Name")
        request.setValue(versionOverride, forHTTPHeaderField: "X-Youtube-Client-Version")
        request.setValue(uaOverride, forHTTPHeaderField: "User-Agent")
        if isVision {
            request.setValue(kind == .visionPipe ? "en" : "en-GB",
                             forHTTPHeaderField: "Accept-Language")
        }
        if let vd { request.setValue(vd, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        // Build 118 root cause (Odunsi/jutsu nothing playing, app
        // fighting for control): ANDROID_VR / VISIONOS are plain
        // clients. Sending the signed-in web cookie + SAPISIDHASH +
        // X-Goog-AuthUser on them is an auth/client mismatch --
        // YouTube refuses with LOGIN_REQUIRED, exactly the bug
        // fixed on Android 0.3.1 (SimpMusic pattern: cookie only
        // to web clients, plain clients always anonymous, no
        // Origin/Referer). Connecting YouTube made resolve WORSE.
        // Plain clients now send no cookie, no Authorization, no
        // AuthUser, no Origin; visitorData is anonymous-harvested
        // only (old possibly signed-tied value abandoned above).
        // The WEB search above keeps the user's login: web is the
        // client that cookie belongs to. Build 169 signed tier is
        // the same rule applied to playback: the login rides ONLY
        // this WEB_REMIX request, reusing the exact cookie /
        // SAPISIDHASH storage the search already uses, with the
        // hash bound to the music Origin it is sent from.
        if kind == .webRemixSigned {
            let auth = await MainActor.run {
                (YouTubeAuth.shared.cookieHeader,
                 YouTubeAuth.shared.authorizationHeader(origin: musicOrigin),
                 YouTubeAuth.shared.isSignedIn)
            }
            guard auth.2, let cookie = auth.0 else {
                PlaybackDiag.noteResolve(tag, "skipped: no signed-in cookie")
                return nil
            }
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
            if let authorization = auth.1 {
                request.setValue(authorization, forHTTPHeaderField: "Authorization")
            }
            request.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")
            request.setValue(musicOrigin, forHTTPHeaderField: "Origin")
            request.setValue(musicOrigin + "/", forHTTPHeaderField: "Referer")
        }
        request.httpBody = data
        // Bounded per client AND by the shared chain deadline.
        request.timeoutInterval = max(1.5, min(6, deadline.timeIntervalSinceNow))

        let payload: Data
        let response: URLResponse
        do {
            (payload, response) = try await URLSession.shared.data(for: request)
        } catch {
            if (error as? URLError)?.code != .cancelled {
                PlaybackDiag.noteResolve(tag, "request failed: \((error as NSError).code) \(error.localizedDescription)")
            }
            return nil
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            PlaybackDiag.noteResolve(tag, "HTTP \(http.statusCode)")
            return nil
        }
        guard let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
            PlaybackDiag.noteResolve(tag, "unreadable answer")
            return nil
        }
        // Keep the visitor id YouTube hands back: later requests reuse it
        // (and it survives a relaunch) with no watch-page fetch.
        if let ctx = json["responseContext"] as? [String: Any],
           let fresh = ctx["visitorData"] as? String, fresh != vd { remember(fresh) }
        if let details = json["videoDetails"] as? [String: Any],
           let knownTitle = details["title"] as? String, !knownTitle.isEmpty {
            let knownAuthor = details["author"] as? String ?? ""
            let knownDuration = Int(details["lengthSeconds"] as? String ?? "") ?? 0
            state.withLock {
                lastKnown[videoId] = (knownTitle, knownAuthor, knownDuration)
            }
        }
        if let playability = json["playabilityStatus"] as? [String: Any],
           let status = playability["status"] as? String, status != "OK" {
            let reason = (playability["reason"] as? String) ?? ""
            PlaybackDiag.noteResolve(tag, "\(status) \(reason)")
            if status == "LOGIN_REQUIRED" {
                noteLoginRequired()
            }
            return nil
        }
        state.withLock { loginRequiredStreak = 0 }
        guard let streaming = json["streamingData"] as? [String: Any],
              let formats = streaming["adaptiveFormats"] as? [[String: Any]] else {
            PlaybackDiag.noteResolve(tag, "no streamingData")
            return nil
        }
        if wantItag == -133 {
            // Video-only MP4: 133 (240p) first, else lowest
            // at/under 360p by height then bitrate. itag 18 is
            // muxed (in formats, not adaptiveFormats) and never
            // picked; WebM/VP9 never picked.
            func kbpsV(_ f: [String: Any]) -> Int {
                ((f["averageBitrate"] as? Int) ?? (f["bitrate"] as? Int) ?? 0) / 1000
            }
            let video = formats.filter {
                ($0["mimeType"] as? String ?? "").contains("video/mp4")
                    && ($0["url"] as? String) != nil
            }
            let pick = video.first { ($0["itag"] as? Int) == 133 }
                ?? video.filter {
                    let h = $0["height"] as? Int ?? 0
                    return h >= 1 && h <= 360
                }.min {
                    let ha = $0["height"] as? Int ?? 0
                    let hb = $1["height"] as? Int ?? 0
                    return ha != hb ? ha < hb : kbpsV($0) < kbpsV($1)
                }
            guard let chosen = pick,
                  let link = chosen["url"] as? String,
                  let streamURL = URL(string: link) else {
                PlaybackDiag.noteResolve(tag, "no low video/mp4 format")
                return nil
            }
            PlaybackDiag.noteResolve(
                tag, "ok video itag \(chosen["itag"] as? Int ?? 0) \(kbpsV(chosen))kbps anon")
            let details = json["videoDetails"] as? [String: Any] ?? [:]
            return Resolved(
                url: streamURL, headers: ["User-Agent": uaOverride],
                title: details["title"] as? String ?? "",
                author: details["author"] as? String ?? "",
                durationSec: Int(details["lengthSeconds"] as? String ?? "") ?? 0,
                itag: chosen["itag"] as? Int ?? 0,
                bitrateKbps: kbpsV(chosen), tier: tag)
        }
        // AAC only: AVPlayer cannot play Opus-in-WebM.
        let audio = formats.filter {
            ($0["mimeType"] as? String ?? "").contains("audio/mp4")
                && ($0["itag"] as? Int ?? 0) != excludeItag
        }
        // High = best AAC by bitrate (141 256k > 140 128k > 139 48k);
        // the old order tried 139 before 141. Low = 139, else the
        // smallest AAC at/under 96 kbps, else 140.
        func kbps(_ f: [String: Any]) -> Int {
            ((f["averageBitrate"] as? Int) ?? (f["bitrate"] as? Int) ?? 0) / 1000
        }
        let pick: [String: Any]?
        if wantItag == 139 {
            pick = audio.first { ($0["itag"] as? Int) == 139 }
                ?? audio.filter { kbps($0) > 0 && kbps($0) <= 96 }.min { kbps($0) < kbps($1) }
                ?? audio.first { ($0["itag"] as? Int) == 140 }
                ?? audio.first
        } else {
            pick = audio.max { kbps($0) < kbps($1) }
                ?? audio.first { ($0["itag"] as? Int) == 140 }
        }
        guard let chosen = pick else {
            PlaybackDiag.noteResolve(tag, "no AAC format")
            return nil
        }
        // Build 170 cipher/n: WEB_REMIX tiers solve a ciphered
        // pick (and transform `n` on a plain pick) via
        // CipherSolver inside this tier's deadline; plain clients
        // keep the build-169 clean miss. ciphered-seen always
        // equals cipher-solved + cipher-failed in the diag.
        let isRemix = kind == .webRemixPo || kind == .webRemixSigned
        var streamURL: URL
        if let link = chosen["url"] as? String, let plain = URL(string: link) {
            streamURL = plain
            let hasN = URLComponents(url: plain, resolvingAgainstBaseURL: false)?
                .queryItems?.contains { $0.name == "n" } ?? false
            if isRemix, hasN {
                // `n` transform is an optimisation on a plain URL
                // (untransformed usually still plays throttled):
                // never spend a 3.4 MB player download on it
                // unless the bundle is cached or time is ample,
                // and reserve time for later tiers / the probe.
                let allowDownload = deadline.timeIntervalSinceNow > 14
                let nDeadline = deadline.addingTimeInterval(kind == .webRemixSigned ? -2 : -5)
                if CipherSolver.hasCachedBundle || allowDownload,
                   nDeadline.timeIntervalSinceNow > 1,
                   let solved = await CipherSolver.solveN(
                       url: plain, videoId: videoId,
                       deadline: nDeadline, allowDownload: allowDownload) {
                    streamURL = solved
                    PlaybackDiag.bump("n-solved")
                    PlaybackDiag.noteResolve(tag, "n transformed")
                }
            }
        } else if let cipher = chosen["signatureCipher"] as? String, !cipher.isEmpty {
            PlaybackDiag.bump("ciphered")
            PlaybackDiag.bump("ciphered-seen")
            guard isRemix else {
                PlaybackDiag.bump("cipher-failed")
                PlaybackDiag.noteResolve(tag, "ciphered on plain client, solver not run")
                return nil
            }
            // REMIXPO is mid-chain: cap the solver so TVSIMPLY/VR
            // keep a chance, and do not start a player download
            // with <9s left. REMIXSIGNED is the last tier: solver
            // may use the signed deadline minus probe reserve.
            // A cached bundle solves with no network either way.
            if !CipherSolver.hasCachedBundle, kind == .webRemixPo,
               deadline.timeIntervalSinceNow < 9 {
                PlaybackDiag.bump("cipher-failed")
                PlaybackDiag.noteResolve(tag, "cipher skipped: budget <9s, no cached player bundle")
                return nil
            }
            let solverDeadline = kind == .webRemixSigned
                ? deadline.addingTimeInterval(-2)
                : min(deadline.addingTimeInterval(-5), Date().addingTimeInterval(10))
            if solverDeadline.timeIntervalSinceNow > 1,
               let solved = await CipherSolver.solveDetailed(
                   signatureCipher: cipher, videoId: videoId, deadline: solverDeadline) {
                streamURL = solved.url
                PlaybackDiag.bump("cipher-solved")
                if solved.nSolved { PlaybackDiag.bump("n-solved") }
                PlaybackDiag.noteResolve(tag, "cipher solved\(solved.nSolved ? " + n" : "") itag \(chosen["itag"] as? Int ?? 0)")
            } else {
                PlaybackDiag.bump("cipher-failed")
                PlaybackDiag.noteResolve(tag, "cipher solve failed (see CIPHER diag)")
                return nil
            }
        } else {
            PlaybackDiag.noteResolve(tag, "no url or signatureCipher on chosen format")
            return nil
        }
        // Bundle194: cpn on every stream link, same cpn as
        // the player body (PipePipe/SimpMusic pattern).
        do {
            var comps = URLComponents(url: streamURL, resolvingAgainstBaseURL: false)
            var items = comps?.queryItems ?? []
            if !items.contains(where: { $0.name == "cpn" }) {
                items.append(URLQueryItem(name: "cpn", value: cpn))
                comps?.queryItems = items
                if let withCpn = comps?.url { streamURL = withCpn }
            }
        }
        if let pot = gvsPoToken {
            // GVS: attach the session PoToken to the stream URL.
            var comps = URLComponents(url: streamURL, resolvingAgainstBaseURL: false)
            var items = comps?.queryItems ?? []
            if !items.contains(where: { $0.name == "pot" }) {
                items.append(URLQueryItem(name: "pot", value: pot))
                comps?.queryItems = items
                if let withPot = comps?.url { streamURL = withPot }
            }
        }
        PlaybackDiag.noteResolve(tag, "ok itag \(chosen["itag"] as? Int ?? 0) \(kbps(chosen))kbps \(kind == .webRemixSigned ? "signed+pot" : "anon")")
        // UA only (SimpMusic pattern): Origin/Referer on a plain
        // client's googlevideo URL invites refusal.
        let headers = ["User-Agent": uaOverride]
        let details = json["videoDetails"] as? [String: Any] ?? [:]
        return Resolved(
            url: streamURL, headers: headers,
            title: details["title"] as? String ?? "",
            author: details["author"] as? String ?? "",
            durationSec: Int(details["lengthSeconds"] as? String ?? "") ?? 0,
            itag: chosen["itag"] as? Int ?? 0,
            bitrateKbps: kbps(chosen), tier: tag)
    }

    /// Probe: 1 KB near the END of the stream (build 165; was the
    /// middle). YouTube enforcement refuses some URLs only past
    /// the first MB or near the tail, so a head/middle request
    /// proves nothing. Network trouble (no answer) hands the URL
    /// on anyway; a refusal (403/404/410) rejects it here and
    /// tierAttempt retries the other AAC rendition (bundle 188).
    enum ProbeResult { case pass, refused }
    private static func probe(_ r: Resolved, deadline: Date) async -> ProbeResult {
        var comps = URLComponents(url: r.url, resolvingAgainstBaseURL: false)
        let length = comps?.queryItems?.first { $0.name == "clen" }?.value.flatMap { Int64($0) } ?? 0
        let at = length > 16384 ? length - 8192 : 0
        var items = comps?.queryItems ?? []
        items.append(URLQueryItem(name: "range", value: "\(at)-\(at + 1023)"))
        comps?.queryItems = items
        guard let url = comps?.url else { return .pass }
        var request = URLRequest(url: url)
        for (k, v) in r.headers { request.setValue(v, forHTTPHeaderField: k) }
        request.timeoutInterval = max(1, min(2.5, deadline.timeIntervalSinceNow))
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 403 || code == 404 || code == 410 {
                PlaybackDiag.noteResolve("PROBE", "refused HTTP \(code) tier \(r.tier) itag \(r.itag)")
                return .refused
            }
            return .pass
        } catch {
            // Cancelled = hedge loser; anything else is network
            // trouble and the URL is handed on as before.
            return (error as? URLError)?.code == .cancelled ? .refused : .pass
        }
    }
}
