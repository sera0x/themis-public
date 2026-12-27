import Foundation
import WebKit

/// PO token via BotGuard in a hidden WKWebView — the SimpMusic/NewPipe
/// pattern: fetch BotGuard challenge, run its JS, snapshot, mint token
/// at GenerateIT. Token is bound to the client it was minted for
/// (build 165: WEB_REMIX in the resolve chain); never reuse a token
/// across clients, and never for VR/VISIONOS/TV plain clients.
///
/// Bundle 188 hardening (build187: REMIXSIGNED "poToken mint
/// failed", signed 0-for-40, REMIXPO won 0):
/// - Mints are SERIALIZED. The old single `continuation`/
///   `webView` pair meant overlapping mints (current + next +
///   previous prefetch resolves) overwrote each other: the
///   first caller hung to its full timeout, which was
///   deadline-3, eating the whole resolve budget.
/// - Circuit breaker: 2 consecutive mint failures skip minting
///   for 30 min (cached tokens still serve), so a broken mint
///   costs ~0 s per song instead of seconds every song.
/// - Every failure names its stage in the POT diag
///   (att / botguard / generate / breaker / timeout) and the
///   BotGuard JS error is reported, not swallowed as "".
/// - att/get carries a browser UA + the visitor id it binds
///   to (the old request sent neither).
/// - timeout 0 = cache-only (small resolve budgets).
@MainActor
final class PoTokenProvider: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = PoTokenProvider()
    private var cache: [String: (token: String, expires: Date)] = [:]
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<String?, Never>?
    /// Serializes mints: the in-flight mint task, if any.
    private var mintInFlight: Task<String?, Never>?
    private var mintFailureStreak = 0
    private var breakerUntil = Date.distantPast

    private static let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15"

    /// `binding` (build 169/188): session identifier for a
    /// session-bound token (visitorData when no dataSyncId is
    /// stored). nil keeps the original videoId-bound mint.
    /// `timeout` 0 means cache-only. `background` mints (the
    /// resolver's prewarm) may use a longer timeout and do not
    /// count a failure toward... they do: a mint that fails in
    /// background would fail in foreground too, and the
    /// breaker is what keeps it off the playback path.
    func token(for videoId: String, clientName: String = "WEB",
               clientVersion: String = "2.20250101.00.00",
               binding: String? = nil,
               visitorData: String? = nil,
               timeout: TimeInterval = 32,
               background: Bool = false) async -> String? {
        let identifier = binding ?? videoId
        let key = clientName + "|" + identifier
        if let hit = cache[key], hit.expires > Date().addingTimeInterval(120) {
            return hit.token
        }
        guard timeout > 0 else { return nil }
        if breakerUntil > Date() {
            if background { return nil }
            PlaybackDiag.bump("pot-breaker-skip")
            PlaybackDiag.noteResolve("POT", "mint skipped: breaker open after \(mintFailureStreak) failures")
            return nil
        }
        // Serialize: wait for any in-flight mint (its result may
        // be exactly this key), then re-check cache/breaker.
        while let running = mintInFlight {
            _ = await running.value
            if let hit = cache[key], hit.expires > Date().addingTimeInterval(120) {
                return hit.token
            }
            if breakerUntil > Date() { return nil }
        }
        let deadline = Date().addingTimeInterval(timeout)
        let task = Task<String?, Never> { @MainActor in
            await self.mint(identifier: identifier, clientName: clientName,
                            clientVersion: clientVersion,
                            visitorData: visitorData, deadline: deadline)
        }
        mintInFlight = task
        let minted = await task.value
        mintInFlight = nil
        if let minted {
            cache[key] = (minted, Date().addingTimeInterval(6 * 3600))
            mintFailureStreak = 0
            PlaybackDiag.bump("pot-mint-ok")
            PlaybackDiag.noteResolve("POT", "mint ok\(background ? " (prewarm)" : "")")
            return minted
        }
        mintFailureStreak += 1
        PlaybackDiag.bump("pot-mint-fail")
        if mintFailureStreak >= 2 {
            breakerUntil = Date().addingTimeInterval(1800)
            PlaybackDiag.noteResolve("POT", "breaker open 30m after \(mintFailureStreak) mint failures")
        }
        return nil
    }

    func clear() { cache.removeAll() }

    private func mint(identifier: String, clientName: String, clientVersion: String,
                      visitorData: String?, deadline: Date) async -> String? {
        // 1. BotGuard challenge
        guard let attURL = URL(string: "https://www.youtube.com/youtubei/v1/att/get?prettyPrint=false") else { return nil }
        var req = URLRequest(url: attURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.safariUA, forHTTPHeaderField: "User-Agent")
        if let visitorData {
            req.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }
        var clientDict: [String: Any] = ["clientName": clientName,
                                         "clientVersion": clientVersion,
                                         "hl": "en", "gl": "US"]
        if let visitorData { clientDict["visitorData"] = visitorData }
        let attBody: [String: Any] = [
            "engagementType": "ENGAGEMENT_TYPE_UNBOUND",
            "context": ["client": clientDict],
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: attBody)
        req.timeoutInterval = max(1, min(6, deadline.timeIntervalSinceNow))
        let challenge: [String: Any]
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let bg = json["bgChallenge"] as? [String: Any] else {
                PlaybackDiag.noteResolve("POT", "att failed HTTP \(code)")
                return nil
            }
            challenge = bg
        } catch {
            PlaybackDiag.noteResolve("POT", "att request failed: \(error.localizedDescription)")
            return nil
        }
        guard let interpreter = challenge["interpreterUrl"] as? [String: Any],
              let jsURL = (interpreter["privateDoNotAccessOrElseSafeScriptWrappedValue"] as? String)
                ?? (interpreter["privateDoNotAccessOrElseTrustedResourceUrlWrappedValue"] as? String),
              let program = challenge["program"] as? String,
              let globalName = challenge["globalName"] as? String else {
            PlaybackDiag.noteResolve("POT", "att challenge missing interpreter/program")
            return nil
        }

        // 2. Run BotGuard JS in hidden WKWebView, snapshot bound
        // to the identifier (videoId, or session visitorData).
        guard deadline.timeIntervalSinceNow > 1,
              let snapshot = await runBotGuard(jsURL: jsURL, globalName: globalName,
                                               program: program, identifier: identifier,
                                               deadline: deadline) else {
            PlaybackDiag.noteResolve("POT", "botguard snapshot failed/timeout")
            return nil
        }

        // 3. Mint at GenerateIT (BgUtils request key)
        guard deadline.timeIntervalSinceNow > 0.5,
              let genURL = URL(string: "https://jnn-pa.googleapis.com/$rpc/google.internal.waa.v1.Waa/GenerateIT") else {
            PlaybackDiag.noteResolve("POT", "generate skipped: deadline")
            return nil
        }
        var gen = URLRequest(url: genURL)
        gen.httpMethod = "POST"
        gen.setValue("application/json+protobuf", forHTTPHeaderField: "Content-Type")
        gen.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        gen.setValue(Self.safariUA, forHTTPHeaderField: "User-Agent")
        gen.httpBody = try? JSONSerialization.data(withJSONObject: ["O43z0dpjhgX20SCx4KAo", snapshot])
        gen.timeoutInterval = max(1, min(6, deadline.timeIntervalSinceNow))
        do {
            let (gdata, response) = try await URLSession.shared.data(for: gen)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200,
                  let arr = try? JSONSerialization.jsonObject(with: gdata) as? [Any],
                  let token = arr.first as? String, !token.isEmpty else {
                PlaybackDiag.noteResolve("POT", "generate failed HTTP \(code)")
                return nil
            }
            return token
        } catch {
            PlaybackDiag.noteResolve("POT", "generate request failed: \(error.localizedDescription)")
            return nil
        }
    }

    private func runBotGuard(jsURL: String, globalName: String, program: String, identifier: String, deadline: Date) async -> String? {
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "themisBg")
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 438, height: 800), configuration: config)
        wv.alpha = 0
        wv.navigationDelegate = self
        webView = wv
        // Bundle 188 ROOT CAUSE: build187 double-escaped the
        // program string interpolation below, so the BotGuard
        // program was never injected -- the JS threw, the catch
        // posted "", and EVERY mint failed. That alone explains
        // REMIXPO/REMIXSIGNED won 0 and cipher seen 0 (never
        // reached). It is a normal interpolation now, like
        // jsURL/globalName/identifier, and JS errors are
        // reported ("ERR:...") instead of swallowed as "".
        let html = """
        <html><head><script src="\(jsURL)"></script></head><body><script>
        (async () => {
          try {
            const bg = window["\(globalName)"];
            if (!bg) throw new Error("botguard global missing");
            const vm = await bg.a(\(programJSON(program)), () => {}, true, undefined, () => {}, [[], []]);
            const snapshot = await new Promise(res => vm.a({contentBinding: {c: \(identifierJSON(identifier)), e: 2}}, res, 2000));
            window.webkit.messageHandlers.themisBg.postMessage(snapshot);
          } catch (e) {
            window.webkit.messageHandlers.themisBg.postMessage("ERR:" + String(e && e.message || e));
          }
        })();
        </script></body></html>
        """
        return await withCheckedContinuation { cont in
            continuation = cont
            wv.loadHTMLString(html, baseURL: URL(string: "https://www.youtube.com"))
            Task { @MainActor in
                let wait = max(0.5, min(12, deadline.timeIntervalSinceNow))
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                if let c = self.continuation { self.continuation = nil; c.resume(returning: nil) }
            }
        }
    }

    private func identifierJSON(_ identifier: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [identifier])
        let s = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return String(s.dropFirst().dropLast())
    }

    private func programJSON(_ program: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [program])
        let s = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return String(s.dropFirst().dropLast())
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let value = message.body as? String
        if let value, value.hasPrefix("ERR:") {
            PlaybackDiag.noteResolve("POT", "botguard JS \(value)")
        }
        if let c = continuation {
            continuation = nil
            let ok = value?.isEmpty == false && value?.hasPrefix("ERR:") == false
            c.resume(returning: ok ? value : nil)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        PlaybackDiag.noteResolve("POT", "botguard page failed: \(error.localizedDescription)")
        if let c = continuation { continuation = nil; c.resume(returning: nil) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        PlaybackDiag.noteResolve("POT", "botguard page failed: \(error.localizedDescription)")
        if let c = continuation { continuation = nil; c.resume(returning: nil) }
    }
}
