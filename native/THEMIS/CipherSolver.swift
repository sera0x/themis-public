import Foundation
import JavaScriptCore

/// Signature-cipher + `n`-parameter solver for the WEB_REMIX tiers
/// (build 170). WEB_REMIX often answers `signatureCipher`-only AAC
/// formats; build 169 counted those (`ciphered`) and returned nil.
/// This file extracts the decipher function, its helper object and
/// the `n` transform from the player JS and evaluates ONLY those
/// extracted pure functions.
///
/// Evaluation choice: JavaScriptCore, not a hidden WKWebView.
/// The extracted functions are pure string transforms with no DOM
/// need; JSC is synchronous, needs no main actor / view hierarchy,
/// and surfaces exceptions directly. Residual gap, named plainly:
/// JSC has no hard interrupt, so a pathological extracted function
/// cannot be timed out mid-evaluation the way a WKWebView could be
/// abandoned. Mitigations: extracted source size caps, banned-token
/// rejection (eval/Function/document/window/timers/network), and
/// deadline checks before evaluation. The transforms themselves
/// are bounded loops over a short input string.
///
/// Extraction generations (own implementation; pattern shapes from
/// yt-dlp/SimpMusic/NewPipe knowledge, no GPL code copied):
///   1. Classic call sites: `s&&d.set(...,encodeURIComponent(F(x)))`
///      for the signature, `b=a.get("n")` then `b=F(b)` / `b=F[0](b)`
///      (array-indexed) for `n`.
///   2. `String.fromCharCode(110)` ("n" without the literal) call
///      sites, and `.set("n", F(...))`.
///   3. Generic decipher: any short split("")/join("") function
///      with helper-object calls, whatever its name (function
///      declaration, var assignment, or arrow).
///   4. Referenced-globals segments: identifiers the extracted
///      body uses (helper object, string table `g.d[...]`, decoder
///      function) are pulled in as balanced-brace source segments
///      and evaluated with it -- never the whole 3.4 MB player.
/// MODERN-PLAYER GAP (probe Dec 24, player e03ac44d
/// player_ias_tcl, base.js 3.4 MB): that player is string-table
/// obfuscated (`g.d[...]` XOR), classic sig/n regexes match 0 and
/// `get("n")` matches 0. If generations 1-4 all miss on the phone,
/// extraction fails CLEANLY: diag `CIPHER: extraction failed
/// player <id> ...`, `cipher-failed` bumped, tier returns nil and
/// the chain falls through exactly as build 169. Never a guessed
/// or fake URL. Whether generation 4 catches the modern player is
/// unproven until Excel's phone diag shows `cipher-solved` > 0.
///
/// Caching: the extracted bundle (not base.js) is cached per
/// player id in UserDefaults. Fresh (<6 h) = zero network. Stale
/// revalidates via the embed page only (same player id = reuse,
/// no 3.4 MB re-download on 3G). Extraction failure is negative-
/// cached 6 h per player id so a modern player does not cost a
/// base.js download on every track.
enum CipherSolver {
    struct Bundle: Codable {
        var playerId: String
        var jsURL: String
        var source: String
        var hasDecipher: Bool
        var hasN: Bool
        var fetchedAt: Double
    }

    struct SolveResult {
        let url: URL
        let nSolved: Bool
    }

    private static let lock = NSLock()
    private static var memoryBundle: Bundle?
    private static let freshTTL: TimeInterval = 6 * 3600
    private static let staleTTL: TimeInterval = 24 * 3600
    private static let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15"

    /// True when a usable bundle is already on the phone, so the
    /// resolver can spend deadline on solving without risking a
    /// multi-MB player download inside a tight tier budget.
    static var hasCachedBundle: Bool {
        lock.withLock {
            guard let b = loadLocked() else { return false }
            return Date().timeIntervalSince1970 - b.fetchedAt < staleTTL
        }
    }

    // MARK: - Public API

    /// Parse a `signatureCipher` (`s=...&sp=sig&url=...`), decipher
    /// `s`, set it as the `sp` query item on `url`, and transform
    /// the `n` query item when present. Nil on any failure or when
    /// the deadline cannot hold the work; never hangs past it
    /// (network timeouts are deadline-bounded; see JSC note above).
    static func solve(signatureCipher: String, videoId: String, deadline: Date) async -> URL? {
        await solveDetailed(signatureCipher: signatureCipher, videoId: videoId, deadline: deadline)?.url
    }

    static func solveDetailed(signatureCipher: String, videoId: String, deadline: Date) async -> SolveResult? {
        guard deadline.timeIntervalSinceNow > 0.5,
              let comps = URLComponents(string: "https://cipher.invalid/?" + signatureCipher),
              let items = comps.queryItems else { return nil }
        var params: [String: String] = [:]
        for item in items { if let v = item.value { params[item.name] = v } }
        guard let s = params["s"], !s.isEmpty,
              let urlString = params["url"], let base = URL(string: urlString) else {
            PlaybackDiag.noteResolve("CIPHER", "signatureCipher missing s/url")
            return nil
        }
        let sp = params["sp"] ?? "sig"
        guard let bundle = await bundle(videoId: videoId, deadline: deadline, allowDownload: true),
              bundle.hasDecipher else { return nil }
        guard deadline.timeIntervalSinceNow > 0.2,
              let deciphered = evaluate(bundle, function: "__themisDecipher", input: s),
              deciphered != s,
              deciphered.count <= s.count,
              deciphered.count >= s.count - 12 else {
            PlaybackDiag.noteResolve("CIPHER", "decipher evaluation failed player \(bundle.playerId)")
            return nil
        }
        var out = URLComponents(url: base, resolvingAgainstBaseURL: false)
        var query = out?.queryItems ?? []
        query.removeAll { $0.name == sp }
        query.append(URLQueryItem(name: sp, value: deciphered))
        var nSolved = false
        if bundle.hasN, let nItem = query.first(where: { $0.name == "n" }),
           let nValue = nItem.value, !nValue.isEmpty,
           deadline.timeIntervalSinceNow > 0.2,
           let transformed = evaluate(bundle, function: "__themisN", input: nValue),
           transformed != nValue, isPlausibleN(transformed, original: nValue) {
            query.removeAll { $0.name == "n" }
            query.append(URLQueryItem(name: "n", value: transformed))
            nSolved = true
        }
        out?.queryItems = query
        guard let url = out?.url else { return nil }
        return SolveResult(url: url, nSolved: nSolved)
    }

    /// Transform the `n` query item of a plain stream URL. Returns
    /// nil when there is no `n`, no confident `n` function, or the
    /// transform fails -- the caller keeps the original URL (an
    /// untransformed `n` usually still plays, throttled; a wrong
    /// transform would break it, so only call-site-identified `n`
    /// functions are ever applied, never a generic guess).
    static func solveN(url: URL, videoId: String, deadline: Date, allowDownload: Bool = true) async -> URL? {
        guard deadline.timeIntervalSinceNow > 0.5,
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let nValue = comps.queryItems?.first(where: { $0.name == "n" })?.value,
              !nValue.isEmpty else { return nil }
        guard let bundle = await bundle(videoId: videoId, deadline: deadline, allowDownload: allowDownload),
              bundle.hasN,
              deadline.timeIntervalSinceNow > 0.2,
              let transformed = evaluate(bundle, function: "__themisN", input: nValue),
              transformed != nValue, isPlausibleN(transformed, original: nValue) else { return nil }
        var query = comps.queryItems ?? []
        query.removeAll { $0.name == "n" }
        query.append(URLQueryItem(name: "n", value: transformed))
        comps.queryItems = query
        return comps.url
    }

    private static func isPlausibleN(_ transformed: String, original: String) -> Bool {
        transformed.count >= max(4, original.count / 2)
            && transformed.count <= original.count * 2 + 16
            && !transformed.contains(" ")
    }

    // MARK: - Player JS fetch + bundle cache

    private static func loadLocked() -> Bundle? {
        if let memoryBundle { return memoryBundle }
        guard let data = UserDefaults.standard.data(forKey: "cipher170.bundle"),
              let decoded = try? JSONDecoder().decode(Bundle.self, from: data) else { return nil }
        memoryBundle = decoded
        return decoded
    }

    private static func save(_ bundle: Bundle) {
        lock.withLock { memoryBundle = bundle }
        if let data = try? JSONEncoder().encode(bundle) {
            UserDefaults.standard.set(data, forKey: "cipher170.bundle")
        }
        UserDefaults.standard.removeObject(forKey: "cipher170.negativePlayerId")
        UserDefaults.standard.removeObject(forKey: "cipher170.negativeUntil")
    }

    private static func saveNegative(playerId: String) {
        UserDefaults.standard.set(playerId, forKey: "cipher170.negativePlayerId")
        UserDefaults.standard.set(Date().timeIntervalSince1970 + freshTTL,
                                  forKey: "cipher170.negativeUntil")
    }

    private static func bundle(videoId: String, deadline: Date, allowDownload: Bool) async -> Bundle? {
        let cached = lock.withLock { loadLocked() }
        let now = Date().timeIntervalSince1970
        if let cached, now - cached.fetchedAt < freshTTL { return cached }
        let negativeUntil = UserDefaults.standard.double(forKey: "cipher170.negativeUntil")
        if negativeUntil > now { return nil }
        let staleUsable = cached.flatMap { now - $0.fetchedAt < staleTTL ? $0 : nil }
        guard allowDownload, deadline.timeIntervalSinceNow > 3 else { return staleUsable }
        // A stale-but-usable bundle beats spending a tight deadline
        // revalidating; only revalidate when time is comfortable.
        if let staleUsable, deadline.timeIntervalSinceNow < 8 { return staleUsable }
        guard let player = await fetchPlayerJSURL(videoId: videoId, deadline: deadline) else {
            return staleUsable
        }
        if var cached, cached.playerId == player.id {
            cached.fetchedAt = now
            save(cached)
            return cached
        }
        if UserDefaults.standard.string(forKey: "cipher170.negativePlayerId") == player.id {
            saveNegative(playerId: player.id)
            PlaybackDiag.noteResolve("CIPHER", "extraction still failing player \(player.id) (negative cache)")
            return nil
        }
        guard deadline.timeIntervalSinceNow > 2.5,
              let js = await download(player.url, deadline: deadline) else { return staleUsable }
        if let extracted = extractBundle(playerJS: js, playerId: player.id, jsURL: player.url.absoluteString) {
            PlaybackDiag.noteResolve(
                "CIPHER",
                "extracted player \(player.id) js \(js.count / 1024)KB decipher \(extracted.hasDecipher ? 1 : 0) n \(extracted.hasN ? 1 : 0)")
            save(extracted)
            return extracted
        }
        PlaybackDiag.noteResolve(
            "CIPHER",
            "extraction failed player \(player.id) js \(js.count / 1024)KB decipher 0 n 0 (modern obfuscated player?)")
        saveNegative(playerId: player.id)
        return nil
    }

    /// Embed page first (task spec), watch page fallback. Extracts
    /// `/s/player/<id>/.../base.js`. Note: embed serves the
    /// player_embed_tcl variant, watch player_ias_tcl; same player
    /// id, and the decipher/n functions are expected to match --
    /// unproven on the modern player, see header gap.
    private static func fetchPlayerJSURL(videoId: String, deadline: Date) async -> (id: String, url: URL)? {
        let pages = ["https://www.youtube.com/embed/\(videoId)",
                     "https://www.youtube.com/watch?v=\(videoId)"]
        for page in pages {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 3, let pageURL = URL(string: page) else { break }
            var request = URLRequest(url: pageURL)
            request.setValue(safariUA, forHTTPHeaderField: "User-Agent")
            request.setValue("PREF=hl=en&tz=UTC; SOCS=CAI", forHTTPHeaderField: "Cookie")
            // Reserve time for the base.js download itself.
            request.timeoutInterval = max(1.5, min(6, remaining - 4))
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            let html = String(decoding: data, as: UTF8.self)
                .replacingOccurrences(of: "\\/", with: "/")
            let ns = html as NSString
            if let m = firstMatch(#"(/s/player/([A-Za-z0-9_-]+)/[A-Za-z0-9_./-]*base\.js)"#, in: ns),
               let path = group(m, 1, ns), let id = group(m, 2, ns),
               let url = URL(string: "https://www.youtube.com" + path) {
                return (id, url)
            }
        }
        PlaybackDiag.noteResolve("CIPHER", "player JS URL not found (embed+watch)")
        return nil
    }

    private static func download(_ url: URL, deadline: Date) async -> String? {
        var request = URLRequest(url: url)
        request.setValue(safariUA, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = max(1, min(12, deadline.timeIntervalSinceNow))
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              data.count > 50_000 else {
            PlaybackDiag.noteResolve("CIPHER", "base.js download failed/short")
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Evaluation

    private static func evaluate(_ bundle: Bundle, function: String, input: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let context = JSContext() else { return nil }
        var failed = false
        context.exceptionHandler = { _, _ in failed = true }
        context.evaluateScript(bundle.source)
        guard !failed,
              let fn = context.objectForKeyedSubscript(function),
              !fn.isUndefined, !fn.isNull,
              let out = fn.call(withArguments: [input]),
              out.isString else { return nil }
        let value: String = out.toString()
        return value.isEmpty ? nil : value
    }

    // MARK: - Extraction

    typealias Fn = (prelude: String, expr: String, body: String)

    /// Internal (not private) so the fixture harness in
    /// native/scripts/cipher170-fixture can prove extraction on a
    /// synthetic classic player JS.
    static func extractBundle(playerJS js: String, playerId: String, jsURL: String) -> Bundle? {
        let ns = js as NSString
        let decipher = extractDecipher(ns)
        let nFn = extractN(ns, excludingBody: decipher?.body)
        guard decipher != nil || nFn != nil else { return nil }
        var source = ""
        if let decipher {
            source += decipher.prelude + "\nvar __themisDecipher = " + decipher.expr + ";\n"
        }
        if let nFn {
            source += nFn.prelude + "\nvar __themisN = " + nFn.expr + ";\n"
        }
        guard source.count < 700_000 else { return nil }
        return Bundle(playerId: playerId, jsURL: jsURL, source: source,
                      hasDecipher: decipher != nil, hasN: nFn != nil,
                      fetchedAt: Date().timeIntervalSince1970)
    }

    private static let namePat = #"[A-Za-z_$][A-Za-z0-9_$]*"#
    private static let dottedPat = #"[A-Za-z_$][A-Za-z0-9_$]*(?:\.[A-Za-z_$][A-Za-z0-9_$]*)?"#

    private static func extractDecipher(_ ns: NSString) -> Fn? {
        let patterns = [
            #"[cs]\s*&&\s*[adf]\.set\([^,]+,\s*encodeURIComponent\(\s*("# + dottedPat + #")(?:\[(\d+)\])?\s*\("#,
            #"\.set\([^,]+,\s*encodeURIComponent\(\s*("# + dottedPat + #")(?:\[(\d+)\])?\s*\("#,
            #"["']signature["']\s*[:=]\s*("# + dottedPat + #")(?:\[(\d+)\])?\s*\("#,
            #"encodeURIComponent\(\s*("# + dottedPat + #")(?:\[(\d+)\])?\s*\([^)]*\)\s*\)"#,
        ]
        for pattern in patterns {
            guard let m = firstMatch(pattern, in: ns), let name = group(m, 1, ns) else { continue }
            let index = group(m, 2, ns).flatMap { Int($0) }
            if let fn = resolveDefinition(ns, name: name, index: index, depth: 0),
               isPlausibleDecipher(fn.body) {
                return fn
            }
        }
        return genericDecipher(ns)
    }

    private static func isPlausibleDecipher(_ body: String) -> Bool {
        guard body.count < 4000, !containsBanned(body), body.contains("return") else { return false }
        if body.contains(".split(") && body.contains(".join(") { return true }
        // Obfuscated-split generation: helper-object calls over the
        // argument with no literal split/join. Accepted only from a
        // named call site; the tail probe rejects a wrong result.
        return body.range(of: #"[A-Za-z_$][A-Za-z0-9_$]*\.[A-Za-z_$][A-Za-z0-9_$]*\("#,
                                                          options: .regularExpression) != nil
    }

    /// Generation 3: short split("")/join("") function with helper
    /// calls (or inline reverse/splice), found by scanning split
    /// occurrences and matching the enclosing function header.
    private static func genericDecipher(_ ns: NSString) -> Fn? {
        let header = #"(?:function\s+("# + namePat + #")\s*\("# + namePat + #"\)|("# + namePat
            + #")\s*=\s*function\s*\("# + namePat + #"\)|("# + namePat + #")\s*=\s*\(?"# + namePat
            + #"\)?\s*=>)\s*\{\s*(?:var\s+)?(?:[A-Za-z_$][A-Za-z0-9_$]*\s*=\s*)?[A-Za-z_$][A-Za-z0-9_$]*$"#
        var best: (score: Int, fn: Fn)?
        var seenNames: Set<String> = []
        for needle in [".split(\"\")", ".split('')"] {
            var search = NSRange(location: 0, length: ns.length)
            var found = 0
            while found < 250 {
                let r = ns.range(of: needle, options: [], range: search)
                if r.location == NSNotFound { break }
                found += 1
                let winStart = max(0, r.location - 220)
                let window = ns.substring(with: NSRange(location: winStart, length: r.location - winStart)) as NSString
                if let m = firstMatch(header, in: window),
                   let name = group(m, 1, window) ?? group(m, 2, window) ?? group(m, 3, window),
                   !seenNames.contains(name) {
                    seenNames.insert(name)
                    if let fn = resolveDefinition(ns, name: name, index: nil, depth: 0),
                       fn.body.count < 1500,
                       fn.body.contains(".join(\"\")") || fn.body.contains(".join('')"),
                       !fn.body.contains("=[function"),
                       !containsBanned(fn.body) {
                        let helperCalls = allMatches(
                            #"[A-Za-z_$][A-Za-z0-9_$]*\.[A-Za-z_$][A-Za-z0-9_$]*\("#,
                            in: fn.body as NSString).count
                        let inlineOps = (fn.body.contains(".reverse(") || fn.body.contains(".splice(")) ? 1 : 0
                        if helperCalls > 0 || inlineOps > 0 {
                            let score = helperCalls * 10 + inlineOps * 5 - fn.body.count / 100
                            if best == nil || score > best!.score { best = (score, fn) }
                        }
                    }
                }
                let next = r.location + 1
                if next >= ns.length { break }
                search = NSRange(location: next, length: ns.length - next)
            }
        }
        return best?.fn
    }

    private static func extractN(_ ns: NSString, excludingBody: String?) -> Fn? {
        let patterns = [
            #"\.get\(["']n["']\)\)\s*&&\s*\(?\s*[A-Za-z_$][A-Za-z0-9_$]*\s*=\s*("# + dottedPat + #")(?:\[(\d+)\])?\s*\("#,
            #"\.get\(["']n["']\)[^;]{0,100}?=\s*("# + dottedPat + #")(?:\[(\d+)\])?\s*\([A-Za-z_$][A-Za-z0-9_$]*\)"#,
            #"\.set\(["']n["']\s*,\s*("# + dottedPat + #")(?:\[(\d+)\])?\s*\("#,
            // get("n") and the transform call separated by a
            // statement boundary: var b=a.get("n"); b&&(b=F(b),...)
            #"\.get\(["']n["']\)[\s\S]{0,120}?=\s*("# + dottedPat + #")(?:\[(\d+)\])?\s*\([A-Za-z_$][A-Za-z0-9_$]*\)"#,
        ]
        for pattern in patterns {
            guard let m = firstMatch(pattern, in: ns), let name = group(m, 1, ns) else { continue }
            let index = group(m, 2, ns).flatMap { Int($0) }
            if let fn = resolveDefinition(ns, name: name, index: index, depth: 0),
               isPlausibleNBody(fn.body, excludingBody: excludingBody) {
                return fn
            }
        }
        // String.fromCharCode(110) generation: the literal "n" never
        // appears; look for a get/assignment/call in the window
        // after the char-code expression.
        let marker = "fromCharCode(110)"
        var search = NSRange(location: 0, length: ns.length)
        var found = 0
        while found < 20 {
            let r = ns.range(of: marker, options: [], range: search)
            if r.location == NSNotFound { break }
            found += 1
            let winEnd = min(ns.length, r.location + 500)
            let window = ns.substring(with: NSRange(location: r.location, length: winEnd - r.location)) as NSString
            if (window as String).contains(".get(") || (window as String).contains(".set("),
               let m = firstMatch(#"=\s*("# + dottedPat + #")(?:\[(\d+)\])?\s*\([A-Za-z_$][A-Za-z0-9_$]*\)"#, in: window),
               let name = group(m, 1, window) {
                let index = group(m, 2, window).flatMap { Int($0) }
                if let fn = resolveDefinition(ns, name: name, index: index, depth: 0),
                   isPlausibleNBody(fn.body, excludingBody: excludingBody) {
                    return fn
                }
            }
            let next = r.location + 1
            if next >= ns.length { break }
            search = NSRange(location: next, length: ns.length - next)
        }
        return nil
    }

    private static func isPlausibleNBody(_ body: String, excludingBody: String?) -> Bool {
        body.count >= 30 && body.count < 30_000
            && body.contains("return")
            && !containsBanned(body)
            && body != excludingBody
    }

    // MARK: - Definition resolution

    /// Resolve a callable name (optionally array-indexed, dotted,
    /// or an alias) to its source. Returns the prelude segments the
    /// body references plus an expression evaluating to the function.
    private static func resolveDefinition(_ ns: NSString, name: String, index: Int?, depth: Int) -> Fn? {
        guard depth < 4 else { return nil }
        let esc = regexEscape(name)
        if let index {
            // var NAME = [fn, fn, ...]; call site NAME[index](x)
            guard !name.contains("."),
                  let m = firstMatch(#"(?<![\w$.])(?:var\s+|let\s+|const\s+)?"# + esc + #"\s*=\s*(\[)"#, in: ns),
                  m.range(at: 1).location != NSNotFound,
                  let arrayRange = balancedRange(ns, openPos: m.range(at: 1).location) else { return nil }
            let elements = splitTopLevel(ns, range: arrayRange)
            guard index < elements.count else { return nil }
            let element = elements[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if element.hasPrefix("function") || element.contains("=>") {
                return literalFn(ns, literal: element)
            }
            if element.range(of: "^" + dottedPat + "$", options: .regularExpression) != nil {
                return resolveDefinition(ns, name: element, index: nil, depth: depth + 1)
            }
            return nil
        }
        // Function declaration: function NAME(a) { ... }
        if !name.contains("."),
           let m = firstMatch(#"function\s+"# + esc + #"\s*\(([^)]*)\)\s*(\{)"#, in: ns),
           m.range(at: 2).location != NSNotFound,
           let bodyRange = balancedRange(ns, openPos: m.range(at: 2).location) {
            let decl = ns.substring(with: NSRange(location: m.range.location,
                                                  length: bodyRange.location + bodyRange.length - m.range.location))
            let body = ns.substring(with: bodyRange)
            let params = splitParams(group(m, 1, ns) ?? "")
            return (prelude(ns, body: body, params: params) + "\n" + decl + ";", name, body)
        }
        // Assignment literal: NAME = function(a) {...} / NAME = a => {...}
        // (also covers OBJ.prop = function... via the escaped dotted name)
        if let fn = assignmentLiteral(ns, escapedName: esc) { return fn }
        // Object-literal property: var OBJ = { prop: function(a) {...} }
        if name.contains(".") {
            let parts = name.split(separator: ".").map(String.init)
            if parts.count == 2,
               let segment = objectSegment(ns, object: parts[0]),
               let m = firstMatch(regexEscape(parts[1]) + #"\s*:\s*(?:function\s*)?\([^)]*\)\s*(\{)"#, in: ns),
               m.range(at: 1).location != NSNotFound,
               let bodyRange = balancedRange(ns, openPos: m.range(at: 1).location) {
                let body = ns.substring(with: bodyRange)
                return (segment + "\n" + prelude(ns, body: body, params: []), name, body)
            }
        }
        // Alias: var NAME = OTHER;
        if let m = firstMatch(#"(?<![\w$.])(?:var\s+|let\s+|const\s+)?"# + esc + #"\s*=\s*("# + dottedPat + #")\s*;"#, in: ns),
           let other = group(m, 1, ns), other != name {
            return resolveDefinition(ns, name: other, index: nil, depth: depth + 1)
        }
        return nil
    }

    private static func assignmentLiteral(_ ns: NSString, escapedName: String) -> Fn? {
        let pattern = #"(?<![\w$.])(?:var\s+|let\s+|const\s+)?"# + escapedName
            + #"\s*=\s*(function\s*\(([^)]*)\)\s*\{|\(?([A-Za-z_$][A-Za-z0-9_$]*)\)?\s*=>\s*\{)"#
        guard let m = firstMatch(pattern, in: ns),
              m.range(at: 1).location != NSNotFound else { return nil }
        let literalStart = m.range(at: 1).location
        let bracePos = literalStart + m.range(at: 1).length - 1
        guard let bodyRange = balancedRange(ns, openPos: bracePos) else { return nil }
        let literal = ns.substring(with: NSRange(location: literalStart,
                                                 length: bodyRange.location + bodyRange.length - literalStart))
        let body = ns.substring(with: bodyRange)
        let params = splitParams(group(m, 2, ns) ?? group(m, 3, ns) ?? "")
        return (prelude(ns, body: body, params: params), "(" + literal + ")", body)
    }

    private static func literalFn(_ ns: NSString, literal: String) -> Fn? {
        let litNS = literal as NSString
        let brace = litNS.range(of: "{").location
        guard brace != NSNotFound,
              let bodyRange = balancedRange(litNS, openPos: brace) else { return nil }
        let body = litNS.substring(with: bodyRange)
        return (prelude(ns, body: body, params: []), "(" + literal + ")", body)
    }

    private static func splitParams(_ raw: String) -> [String] {
        raw.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: - Referenced-globals prelude (segment evaluation)

    private static let builtins: Set<String> = [
        "var", "let", "const", "function", "return", "if", "else", "for", "while",
        "do", "switch", "case", "break", "continue", "new", "typeof", "instanceof",
        "in", "of", "try", "catch", "finally", "throw", "delete", "void", "this",
        "true", "false", "null", "undefined", "String", "Number", "Boolean",
        "Array", "Object", "Math", "JSON", "RegExp", "Error", "Date", "parseInt",
        "parseFloat", "isNaN", "encodeURIComponent", "decodeURIComponent", "NaN",
        "Infinity", "arguments",
    ]

    private static func containsBanned(_ source: String) -> Bool {
        for token in ["document", "window", "navigator", "location", "eval(",
                      "Function(", "setTimeout", "setInterval", "fetch(",
                      "XMLHttpRequest", "localStorage", "while(true)",
                      "while (true)", "for(;;)", "for (;;)"] {
            if source.contains(token) { return true }
        }
        return false
    }

    /// Pull in source segments for identifiers the body references:
    /// helper objects (`Ab.r(a,2)`), string tables (`g.d[12]`), and
    /// free decoder functions. Each segment is a balanced literal /
    /// declaration, size-capped and banned-token checked. Segments
    /// that cannot be isolated are skipped; evaluation then throws
    /// and the solve fails cleanly instead of guessing.
    private static func prelude(_ ns: NSString, body: String, params: [String]) -> String {
        let bodyNS = body as NSString
        var locals = Set(params)
        for m in allMatches(#"(?:var|let|const|function|catch\s*\()\s*([A-Za-z_$][A-Za-z0-9_$]*)"#, in: bodyNS) {
            if let local = group(m, 1, bodyNS) { locals.insert(local) }
        }
        for m in allMatches(#"function\s*(?:[A-Za-z_$][A-Za-z0-9_$]*)?\s*\(([^)]*)\)"#, in: bodyNS) {
            for p in splitParams(group(m, 1, bodyNS) ?? "") { locals.insert(p) }
        }
        var parts: [String] = []
        var included: Set<String> = []
        var total = 0
        // Helper / table objects first: OBJ.something
        for m in allMatches(#"([A-Za-z_$][A-Za-z0-9_$]*)\.[A-Za-z_$][A-Za-z0-9_$]*"#, in: bodyNS) {
            guard let obj = group(m, 1, bodyNS),
                  !locals.contains(obj), !builtins.contains(obj),
                  !included.contains(obj), total < 500_000 else { continue }
            if let segment = objectSegment(ns, object: obj) {
                parts.append(segment)
                included.insert(obj)
                total += segment.count
            }
        }
        // Free identifiers: decoder functions, tables, constants.
        for m in allMatches(#"(?<![\w$.])([A-Za-z_$][A-Za-z0-9_$]*)"#, in: bodyNS) {
            guard let ident = group(m, 1, bodyNS),
                  !locals.contains(ident), !builtins.contains(ident),
                  !included.contains(ident), total < 500_000 else { continue }
            included.insert(ident)
            if let segment = globalSegment(ns, name: ident) {
                parts.append(segment)
                total += segment.count
            }
        }
        return parts.joined(separator: "\n")
    }

    /// `var OBJ = {...};` plus any `OBJ.prop = {...}/[...]/function`
    /// segment assignments (string-table construction shape).
    private static func objectSegment(_ ns: NSString, object: String) -> String? {
        let esc = regexEscape(object)
        var parts: [String] = []
        if let m = firstMatch(#"(?<![\w$.])(?:var\s+|let\s+|const\s+)?"# + esc + #"\s*=\s*(\{)"#, in: ns),
           m.range(at: 1).location != NSNotFound,
           let range = balancedRange(ns, openPos: m.range(at: 1).location) {
            let literal = ns.substring(with: range)
            if literal.count < 400_000, !containsBanned(literal) {
                parts.append("var \(object) = \(literal);")
            }
        }
        let assignPattern = #"(?<![\w$.])"# + esc
            + #"\.([A-Za-z_$][A-Za-z0-9_$]*)\s*=\s*(\{|\[|function\s*\([^)]*\)\s*\{|\(?[A-Za-z_$][A-Za-z0-9_$]*\)?\s*=>\s*\{)"#
        for m in allMatches(assignPattern, in: ns, limit: 20) {
            guard let prop = group(m, 1, ns), m.range(at: 2).location != NSNotFound else { continue }
            let start = m.range(at: 2).location
            let opener = ns.character(at: start + m.range(at: 2).length - 1)
            guard opener == 123 || opener == 91,
                  let range = balancedRange(ns, openPos: start + m.range(at: 2).length - 1) else { continue }
            let tail = ns.substring(with: range)
            let head = ns.substring(with: NSRange(location: start, length: m.range(at: 2).length - 1))
            let literal = head + tail
            if literal.count < 400_000, !containsBanned(literal) {
                if parts.isEmpty { parts.append("var \(object) = {};") }
                parts.append("\(object).\(prop) = \(literal);")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    private static func globalSegment(_ ns: NSString, name: String) -> String? {
        let esc = regexEscape(name)
        // Object/array literal: var NAME = {...} / [...]
        if let m = firstMatch(#"(?<![\w$.])(?:var\s+|let\s+|const\s+)?"# + esc + #"\s*=\s*(\{|\[)"#, in: ns),
           m.range(at: 1).location != NSNotFound,
           let range = balancedRange(ns, openPos: m.range(at: 1).location) {
            let literal = ns.substring(with: range)
            if literal.count < 400_000, !containsBanned(literal) {
                return "var \(name) = \(literal);"
            }
            return nil
        }
        // Function declaration (decoder shape).
        if let m = firstMatch(#"function\s+"# + esc + #"\s*\([^)]*\)\s*(\{)"#, in: ns),
           m.range(at: 1).location != NSNotFound,
           let range = balancedRange(ns, openPos: m.range(at: 1).location) {
            let decl = ns.substring(with: NSRange(location: m.range.location,
                                                  length: range.location + range.length - m.range.location))
            if decl.count < 100_000, !containsBanned(decl) { return decl + ";" }
            return nil
        }
        // Function/arrow assignment.
        if let m = firstMatch(#"(?<![\w$.])(?:var\s+|let\s+|const\s+)?"# + esc
                              + #"\s*=\s*(function\s*\([^)]*\)\s*\{|\(?[A-Za-z_$][A-Za-z0-9_$]*\)?\s*=>\s*\{)"#, in: ns),
           m.range(at: 1).location != NSNotFound {
            let start = m.range(at: 1).location
            let bracePos = start + m.range(at: 1).length - 1
            if let range = balancedRange(ns, openPos: bracePos) {
                let literal = ns.substring(with: NSRange(location: start,
                                                         length: range.location + range.length - start))
                if literal.count < 100_000, !containsBanned(literal) {
                    return "var \(name) = \(literal);"
                }
            }
            return nil
        }
        // String/number/bool constant.
        if let m = firstMatch(#"(?<![\w$.])(?:var\s+|let\s+|const\s+)?"# + esc
                              + #"\s*=\s*("[^"]{0,2000}"|'[^']{0,2000}'|-?\d+(?:\.\d+)?|true|false)\s*[;,]"#, in: ns),
           let value = group(m, 1, ns) {
            return "var \(name) = \(value);"
        }
        return nil
    }

    // MARK: - Regex + balanced-scan helpers

    private static func regexEscape(_ name: String) -> String {
        name.replacingOccurrences(of: "$", with: "\\$")
            .replacingOccurrences(of: ".", with: "\\.")
    }

    private static func firstMatch(_ pattern: String, in ns: NSString) -> NSTextCheckingResult? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        return re.firstMatch(in: ns as String, range: NSRange(location: 0, length: ns.length))
    }

    private static func allMatches(_ pattern: String, in ns: NSString, limit: Int = 300) -> [NSTextCheckingResult] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        var out: [NSTextCheckingResult] = []
        re.enumerateMatches(in: ns as String, range: NSRange(location: 0, length: ns.length)) { match, _, stop in
            if let match { out.append(match) }
            if out.count >= limit { stop.pointee = true }
        }
        return out
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, _ ns: NSString) -> String? {
        guard index < match.numberOfRanges else { return nil }
        let range = match.range(at: index)
        guard range.location != NSNotFound else { return nil }
        return ns.substring(with: range)
    }

    /// Balanced {}, [] or () range starting at `openPos`, skipping
    /// strings, template literals, comments and regex literals
    /// (heuristic: `/` after an operator/opening punctuation).
    private static func balancedRange(_ ns: NSString, openPos: Int) -> NSRange? {
        guard openPos >= 0, openPos < ns.length else { return nil }
        let open = ns.character(at: openPos)
        let close: unichar = open == 123 ? 125 : (open == 91 ? 93 : 41)
        var depth = 0
        var i = openPos
        var prev: unichar = 0
        while i < ns.length {
            let c = ns.character(at: i)
            if c == 34 || c == 39 || c == 96 {
                i = skipString(ns, from: i, quote: c)
                prev = c
                continue
            }
            if c == 47, i + 1 < ns.length {
                let next = ns.character(at: i + 1)
                if next == 47 {
                    while i < ns.length, ns.character(at: i) != 10 { i += 1 }
                    continue
                }
                if next == 42 {
                    i += 2
                    while i + 1 < ns.length,
                          !(ns.character(at: i) == 42 && ns.character(at: i + 1) == 47) { i += 1 }
                    i = min(ns.length, i + 2)
                    continue
                }
                if isRegexStart(prev) {
                    i = skipRegex(ns, from: i)
                    prev = 47
                    continue
                }
            }
            if c == open {
                depth += 1
            } else if c == close {
                depth -= 1
                if depth == 0 {
                    return NSRange(location: openPos, length: i - openPos + 1)
                }
            }
            if c != 32, c != 10, c != 13, c != 9 { prev = c }
            i += 1
        }
        return nil
    }

    private static func isRegexStart(_ prev: unichar) -> Bool {
        if prev == 0 { return true }
        // ( , = : [ ! & | ? { } ; + - * % < > ^ ~
        let starters: [unichar] = [40, 44, 61, 58, 91, 33, 38, 124, 63, 123,
                                   125, 59, 43, 45, 42, 37, 60, 62, 94, 126]
        return starters.contains(prev)
    }

    private static func skipString(_ ns: NSString, from start: Int, quote: unichar) -> Int {
        var i = start + 1
        while i < ns.length {
            let c = ns.character(at: i)
            if c == 92 { i += 2; continue }
            if c == quote { return i + 1 }
            i += 1
        }
        return ns.length
    }

    private static func skipRegex(_ ns: NSString, from start: Int) -> Int {
        var i = start + 1
        var inClass = false
        while i < ns.length {
            let c = ns.character(at: i)
            if c == 92 { i += 2; continue }
            if c == 91 { inClass = true }
            if c == 93 { inClass = false }
            if c == 47, !inClass { return i + 1 }
            if c == 10 { return i }
            i += 1
        }
        return ns.length
    }

    /// Top-level comma split of an array literal range (brackets
    /// included). Empty holes keep their index as "".
    private static func splitTopLevel(_ ns: NSString, range: NSRange) -> [String] {
        var elements: [String] = []
        var depth = 0
        var start = range.location + 1
        var i = start
        let end = range.location + range.length - 1
        var prev: unichar = 91
        while i < end {
            let c = ns.character(at: i)
            if c == 34 || c == 39 || c == 96 {
                i = skipString(ns, from: i, quote: c)
                prev = c
                continue
            }
            if c == 47, i + 1 < end, isRegexStart(prev) {
                let next = ns.character(at: i + 1)
                if next != 47, next != 42 {
                    i = skipRegex(ns, from: i)
                    prev = 47
                    continue
                }
            }
            if c == 123 || c == 91 || c == 40 {
                depth += 1
            } else if c == 125 || c == 93 || c == 41 {
                depth -= 1
            } else if c == 44, depth == 0 {
                elements.append(ns.substring(with: NSRange(location: start, length: i - start)))
                start = i + 1
            }
            if c != 32, c != 10, c != 13, c != 9 { prev = c }
            i += 1
        }
        let tail = ns.substring(with: NSRange(location: start, length: max(0, end - start)))
        if !tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !elements.isEmpty {
            elements.append(tail)
        }
        return elements
    }
}
