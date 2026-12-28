import Foundation
import UIKit
import WebKit

/// PO token via BotGuard in a hidden WKWebView — BgUtils flow,
/// proven stage by stage 2026-12-27 (VM, jsdom + bgutils-js):
///
/// ROOT CAUSE of mint ok 0 / fail 13 (build190 diag): the old
/// JS called `vm.a({contentBinding...}, cb, 2000)` on the
/// return value of `bg.a(program, ...)`. That return value is
/// an ARRAY ([syncSnapshotFunction, ...]), not an object —
/// reproduced exactly: "vm.a is not a function". Every mint
/// threw there, breaker opened, REMIXPO/REMIXSIGNED dead.
/// Two more latent breaks behind it:
/// - GenerateIT without `x-goog-api-key` = HTTP 403
///   ACCESS_DENIED (proven); with the BgUtils headers = 200.
/// - GenerateIT returns an INTEGRITY token, not a PO token.
///   The final token is minted locally by the WebPO minter
///   (webPoSignalOutput[0]) bound to each identifier.
///
/// Correct flow (LuanRT/BgUtils BotGuardClient + WebPoMinter):
/// 1. att/get challenge (WEB_REMIX) — proven 200.
/// 2. Interpreter JS in WKWebView; `bg.a(program, setupCb,
///    true, undefined, telemetry, [[],[]], undefined, false,
///    logger)`; setupCb receives asyncSnapshotFunction.
/// 3. asyncSnapshot(cb, [contentBinding?, signedTimestamp?,
///    webPoSignalOutput, skipPrivacyBuffer?]) — snapshot with
///    ONLY webPoSignalOutput; signal[0] is getMinter.
/// 4. GenerateIT [requestKey, snapshot] + x-goog-api-key +
///    x-user-agent grpc-web-javascript/0.1 -> [integrityToken,
///    ttlSecs, refreshThreshold]. Proven 200, ttl 43200.
/// 5. mintCallback = await signal[0](base64ToU8(integrity));
///    token = websafeB64(await mintCallback(utf8(identifier))).
///
/// The WKWebView + minter stay ALIVE (alpha 0, key window):
/// one integrity setup (~seconds, prewarmed in background)
/// then every player/GVS token mints locally in ms — no
/// per-song mint eating the resolve stage, no 4 s cap race.
/// Integrity refreshes at ttl; visitor rotation clears all.
/// Breaker: 2 setup failures -> 30 min skip (cached tokens
/// still serve); stage named in POT diag on every failure.
@MainActor
final class PoTokenProvider: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = PoTokenProvider()
    private var cache: [String: (token: String, expires: Date)] = [:]
    private var webView: WKWebView?
    private var snapshotContinuation: CheckedContinuation<String?, Never>?
    private var minterReady = false
    private var integrityExpires = Date.distantPast
    private var setupInFlight: Task<Bool, Never>?
    private var mintFailureStreak = 0
    private var breakerUntil = Date.distantPast
    /// Bumped by clear() (visitor rotation): an in-flight setup
    /// for the old visitor must not mark the minter ready.
    private var generation = 0

    private static let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15"
    // BgUtils GOOG_API_KEY (public web-client key, same for
    // every YouTube web session; not a user credential).
    private static let googAPIKey = "AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw"
    private static let requestKey = "O43z0dpjhgX20SCx4KAo"

    /// Token bound to `binding ?? videoId` (videoId = player
    /// slot, visitorData = GVS/session slot). timeout 0 =
    /// cache/minter only, never a fresh setup.
    func token(for videoId: String, clientName: String = "WEB_REMIX",
               clientVersion: String = "1.20260114.03.00",
               binding: String? = nil,
               visitorData: String? = nil,
               timeout: TimeInterval = 32,
               background: Bool = false) async -> String? {
        let identifier = binding ?? videoId
        let key = clientName + "|" + identifier
        if let hit = cache[key], hit.expires > Date().addingTimeInterval(120) {
            return hit.token
        }
        let deadline = Date().addingTimeInterval(max(0, timeout))
        if !minterReady || integrityExpires <= Date() {
            guard timeout > 0 else { return nil }
            if breakerUntil > Date() {
                if !background {
                    PlaybackDiag.bump("pot-breaker-skip")
                    PlaybackDiag.noteResolve("POT", "setup skipped: breaker open after \(mintFailureStreak) failures")
                }
                return nil
            }
            let ok = await ensureMinter(clientName: clientName,
                                        clientVersion: clientVersion,
                                        visitorData: visitorData,
                                        deadline: deadline)
            guard ok else { return nil }
        }
        guard let wv = webView else { return nil }
        do {
            let result = try await wv.callAsyncJavaScript(
                "return await window.__themisMint(identifier);",
                arguments: ["identifier": identifier],
                in: nil, contentWorld: .page)
            guard let token = result as? String, !token.isEmpty else {
                PlaybackDiag.noteResolve("POT", "minter returned empty")
                return nil
            }
            cache[key] = (token, min(integrityExpires,
                                     Date().addingTimeInterval(6 * 3600)))
            PlaybackDiag.bump("pot-mint-ok")
            PlaybackDiag.noteResolve("POT", "mint ok\(background ? " (prewarm)" : "")")
            return token
        } catch {
            PlaybackDiag.bump("pot-mint-fail")
            PlaybackDiag.noteResolve("POT", "minter JS failed: \(error.localizedDescription)")
            minterReady = false
            return nil
        }
    }

    /// Visitor rotation: tokens + minter bound to the old
    /// session must never ride the new one.
    func clear() {
        generation += 1
        cache.removeAll()
        minterReady = false
        integrityExpires = .distantPast
        webView?.removeFromSuperview()
        webView = nil
    }

    private func ensureMinter(clientName: String, clientVersion: String,
                              visitorData: String?, deadline: Date) async -> Bool {
        if let running = setupInFlight {
            // Share the in-flight setup, bounded by our deadline.
            let wait = deadline.timeIntervalSinceNow
            guard wait > 0 else { return false }
            return await withTaskGroup(of: Bool.self) { group in
                group.addTask { await running.value }
                group.addTask {
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    return false
                }
                let first = await group.next() ?? false
                group.cancelAll()
                return first && self.minterReady
            }
        }
        let task = Task<Bool, Never> { @MainActor in
            await self.setup(clientName: clientName,
                             clientVersion: clientVersion,
                             visitorData: visitorData,
                             deadline: deadline)
        }
        setupInFlight = task
        let ok = await task.value
        setupInFlight = nil
        if ok {
            mintFailureStreak = 0
        } else {
            mintFailureStreak += 1
            PlaybackDiag.bump("pot-mint-fail")
            if mintFailureStreak >= 2 {
                breakerUntil = Date().addingTimeInterval(1800)
                PlaybackDiag.noteResolve("POT", "breaker open 30m after \(mintFailureStreak) setup failures")
            }
        }
        return ok
    }

    private func setup(clientName: String, clientVersion: String,
                       visitorData: String?, deadline: Date) async -> Bool {
        let setupGen = generation
        // 1. BotGuard challenge.
        guard let attURL = URL(string: "https://www.youtube.com/youtubei/v1/att/get?prettyPrint=false") else { return false }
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
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "engagementType": "ENGAGEMENT_TYPE_UNBOUND",
            "context": ["client": clientDict],
        ])
        req.timeoutInterval = max(1, min(6, deadline.timeIntervalSinceNow))
        let challenge: [String: Any]
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let bg = json["bgChallenge"] as? [String: Any] else {
                PlaybackDiag.noteResolve("POT", "att failed HTTP \(code)")
                return false
            }
            challenge = bg
        } catch {
            PlaybackDiag.noteResolve("POT", "att request failed: \(error.localizedDescription)")
            return false
        }
        guard let interpreter = challenge["interpreterUrl"] as? [String: Any],
              var jsURL = (interpreter["privateDoNotAccessOrElseSafeScriptWrappedValue"] as? String)
                ?? (interpreter["privateDoNotAccessOrElseTrustedResourceUrlWrappedValue"] as? String),
              let program = challenge["program"] as? String,
              let globalName = challenge["globalName"] as? String else {
            PlaybackDiag.noteResolve("POT", "att challenge missing interpreter/program")
            return false
        }
        if jsURL.hasPrefix("//") { jsURL = "https:" + jsURL }

        // 2+3. Interpreter + snapshot in a kept-alive WKWebView.
        guard deadline.timeIntervalSinceNow > 1,
              let snapshot = await runBotGuard(jsURL: jsURL, globalName: globalName,
                                               program: program, deadline: deadline) else {
            PlaybackDiag.noteResolve("POT", "botguard snapshot failed/timeout")
            return false
        }

        // 4. GenerateIT -> integrity token.
        guard deadline.timeIntervalSinceNow > 0.5,
              let genURL = URL(string: "https://jnn-pa.googleapis.com/$rpc/google.internal.waa.v1.Waa/GenerateIT") else {
            PlaybackDiag.noteResolve("POT", "generate skipped: deadline")
            return false
        }
        var gen = URLRequest(url: genURL)
        gen.httpMethod = "POST"
        gen.setValue("application/json+protobuf", forHTTPHeaderField: "Content-Type")
        gen.setValue(Self.googAPIKey, forHTTPHeaderField: "x-goog-api-key")
        gen.setValue("grpc-web-javascript/0.1", forHTTPHeaderField: "x-user-agent")
        gen.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        gen.setValue(Self.safariUA, forHTTPHeaderField: "User-Agent")
        gen.httpBody = try? JSONSerialization.data(withJSONObject: [Self.requestKey, snapshot])
        gen.timeoutInterval = max(1, min(6, deadline.timeIntervalSinceNow))
        let integrity: String
        var ttl: TimeInterval = 6 * 3600
        do {
            let (gdata, response) = try await URLSession.shared.data(for: gen)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200,
                  let arr = try? JSONSerialization.jsonObject(with: gdata) as? [Any],
                  let token = arr.first as? String, !token.isEmpty else {
                PlaybackDiag.noteResolve("POT", "generate failed HTTP \(code)")
                return false
            }
            integrity = token
            if arr.count > 1, let secs = arr[1] as? NSNumber {
                ttl = min(max(secs.doubleValue - 300, 600), 12 * 3600)
            }
        } catch {
            PlaybackDiag.noteResolve("POT", "generate request failed: \(error.localizedDescription)")
            return false
        }

        // 5. Hand integrity to the kept-alive minter.
        guard let wv = webView else { return false }
        do {
            let result = try await wv.callAsyncJavaScript(
                "return await window.__themisSetIntegrity(integrity);",
                arguments: ["integrity": integrity],
                in: nil, contentWorld: .page)
            guard (result as? String) == "function" else {
                PlaybackDiag.noteResolve("POT", "minter init returned \(String(describing: result))")
                return false
            }
        } catch {
            PlaybackDiag.noteResolve("POT", "minter init JS failed: \(error.localizedDescription)")
            return false
        }
        guard setupGen == generation else {
            PlaybackDiag.noteResolve("POT", "setup discarded: visitor rotated mid-setup")
            return false
        }
        integrityExpires = Date().addingTimeInterval(ttl)
        minterReady = true
        PlaybackDiag.noteResolve("POT", "minter ready, integrity ttl \(Int(ttl))s")
        return true
    }

    private func runBotGuard(jsURL: String, globalName: String,
                             program: String, deadline: Date) async -> String? {
        webView?.removeFromSuperview()
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "themisBg")
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844),
                           configuration: config)
        wv.alpha = 0
        wv.isUserInteractionEnabled = false
        wv.customUserAgent = Self.safariUA
        wv.navigationDelegate = self
        webView = wv
        // Attached to the key window: off-window WKWebViews are
        // throttled/suspended by iOS and BotGuard timers stall.
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
        window?.addSubview(wv)
        let html = """
        <html><head><script src="\(jsURL)"></script></head><body><script>
        window.__themisSignal = [];
        window.__themisMintCallback = null;
        window.__themisTimeout = (p, ms, what) => Promise.race([p,
          new Promise((_, rej) =>
            setTimeout(() => rej(new Error(what + " timeout")), ms))]);
        window.__themisSetIntegrity = async (integrity) => {
          const b64 = integrity.replace(/-/g, '+').replace(/_/g, '/').replace(/\\./g, '=');
          const raw = atob(b64);
          const bytes = new Uint8Array(raw.length);
          for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
          window.__themisMintCallback = await window.__themisTimeout(
            window.__themisSignal[0](bytes), 8000, "minter init");
          return typeof window.__themisMintCallback;
        };
        window.__themisMint = async (identifier) => {
          const out = await window.__themisTimeout(
            window.__themisMintCallback(
              new TextEncoder().encode(identifier)), 5000, "mint");
          let s = '';
          for (let i = 0; i < out.length; i += 8192) {
            s += String.fromCharCode.apply(null, out.subarray(i, i + 8192));
          }
          return btoa(s).replace(/\\+/g, '-').replace(/\\//g, '_');
        };
        (async () => {
          try {
            const bg = window["\(globalName)"];
            if (!bg || !bg.a) throw new Error("botguard global missing");
            let asyncSnapshot = null;
            const setup = (a) => { asyncSnapshot = a; };
            await window.__themisTimeout(
              bg.a(\(jsonString(program)), setup, true, undefined,
                   () => {}, [[], []], undefined, false, []),
              8000, "botguard setup");
            // Bundle192: setup callback can fire after bg.a
            // returns -- poll briefly instead of failing at once.
            for (let i = 0; i < 80 && !asyncSnapshot; i++)
              await new Promise(r => setTimeout(r, 100));
            if (!asyncSnapshot) throw new Error("asyncSnapshot missing");
            const snapshot = await window.__themisTimeout(
              new Promise(res =>
                asyncSnapshot(res, [undefined, undefined,
                                    window.__themisSignal, undefined])),
              8000, "asyncSnapshot");
            if (!snapshot) throw new Error("snapshot empty");
            if (typeof window.__themisSignal[0] !== 'function')
              throw new Error("webPoSignalOutput empty");
            window.webkit.messageHandlers.themisBg.postMessage(snapshot);
          } catch (e) {
            window.webkit.messageHandlers.themisBg
              .postMessage("ERR:" + String(e && e.message || e));
          }
        })();
        </script></body></html>
        """
        return await withCheckedContinuation { cont in
            snapshotContinuation = cont
            wv.loadHTMLString(html, baseURL: URL(string: "https://www.youtube.com"))
            Task { @MainActor in
                let wait = max(0.5, min(12, deadline.timeIntervalSinceNow))
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                if let c = self.snapshotContinuation {
                    self.snapshotContinuation = nil
                    c.resume(returning: nil)
                }
            }
        }
    }

    private func jsonString(_ value: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [value])
        let s = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return String(s.dropFirst().dropLast())
    }

    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        let value = message.body as? String
        if let value, value.hasPrefix("ERR:") {
            PlaybackDiag.noteResolve("POT", "botguard JS \(value)")
        }
        if let c = snapshotContinuation {
            snapshotContinuation = nil
            let ok = value?.isEmpty == false && value?.hasPrefix("ERR:") == false
            c.resume(returning: ok ? value : nil)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!,
                 withError error: Error) {
        PlaybackDiag.noteResolve("POT", "botguard page failed: \(error.localizedDescription)")
        if let c = snapshotContinuation {
            snapshotContinuation = nil
            c.resume(returning: nil)
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        PlaybackDiag.noteResolve("POT", "botguard page failed: \(error.localizedDescription)")
        if let c = snapshotContinuation {
            snapshotContinuation = nil
            c.resume(returning: nil)
        }
    }
}
