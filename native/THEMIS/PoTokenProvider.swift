import Foundation
import WebKit

/// PO token via BotGuard in a hidden WKWebView — the SimpMusic/NewPipe
/// pattern: fetch BotGuard challenge, run its JS, snapshot, mint token
/// at GenerateIT. Token is bound to the client it was minted for
/// (build 165: WEB_REMIX in the resolve chain); never reuse a token
/// across clients, and never for VR/VISIONOS/TV plain clients.
@MainActor
final class PoTokenProvider: NSObject, WKScriptMessageHandler {
    static let shared = PoTokenProvider()
    private var cache: [String: (token: String, expires: Date)] = [:]
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<String?, Never>?

    /// `binding` (build 169): session identifier for a
    /// session-bound token (visitorData when no dataSyncId is
    /// stored). nil keeps the original videoId-bound mint.
    func token(for videoId: String, clientName: String = "WEB",
               clientVersion: String = "2.20250101.00.00",
               binding: String? = nil,
               timeout: TimeInterval = 32) async -> String? {
        let identifier = binding ?? videoId
        let key = clientName + "|" + identifier
        if let hit = cache[key], hit.expires > Date().addingTimeInterval(120) {
            return hit.token
        }
        // Build 169: mint is deadline-bounded end to end (att +
        // BotGuard + GenerateIT share `timeout`); a slow mint is
        // a clean miss inside the caller's budget, never an
        // unbounded wait past it.
        let mintDeadline = Date().addingTimeInterval(timeout)
        guard let minted = await mint(identifier: identifier, clientName: clientName,
                                      clientVersion: clientVersion,
                                      deadline: mintDeadline) else { return nil }
        cache[key] = (minted, Date().addingTimeInterval(6 * 3600))
        return minted
    }

    func clear() { cache.removeAll() }

    private func mint(identifier: String, clientName: String, clientVersion: String, deadline: Date) async -> String? {
        // 1. BotGuard challenge
        guard let attURL = URL(string: "https://www.youtube.com/youtubei/v1/att/get?prettyPrint=false") else { return nil }
        var req = URLRequest(url: attURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let attBody: [String: Any] = [
            "engagementType": "ENGAGEMENT_TYPE_UNBOUND",
            "context": ["client": ["clientName": clientName, "clientVersion": clientVersion, "hl": "en", "gl": "US"]],
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: attBody)
        req.timeoutInterval = max(1, min(10, deadline.timeIntervalSinceNow))
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let challenge = json["bgChallenge"] as? [String: Any],
              let interpreter = challenge["interpreterUrl"] as? [String: Any],
              let jsURL = (interpreter["privateDoNotAccessOrElseSafeScriptWrappedValue"] as? String)
                ?? (interpreter["privateDoNotAccessOrElseTrustedResourceUrlWrappedValue"] as? String),
              let program = challenge["program"] as? String,
              let globalName = challenge["globalName"] as? String else { return nil }

        // 2. Run BotGuard JS in hidden WKWebView, snapshot bound
        // to the identifier (videoId, or session visitorData).
        guard deadline.timeIntervalSinceNow > 1,
              let snapshot = await runBotGuard(jsURL: jsURL, globalName: globalName,
                                               program: program, identifier: identifier,
                                               deadline: deadline) else { return nil }

        // 3. Mint at GenerateIT (BgUtils request key)
        guard let genURL = URL(string: "https://jnn-pa.googleapis.com/$rpc/google.internal.waa.v1.Waa/GenerateIT") else { return nil }
        var gen = URLRequest(url: genURL)
        gen.httpMethod = "POST"
        gen.setValue("application/json+protobuf", forHTTPHeaderField: "Content-Type")
        gen.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        gen.httpBody = try? JSONSerialization.data(withJSONObject: ["O43z0dpjhgX20SCx4KAo", snapshot])
        gen.timeoutInterval = max(1, min(10, deadline.timeIntervalSinceNow))
        guard let (gdata, _) = try? await URLSession.shared.data(for: gen),
              let arr = try? JSONSerialization.jsonObject(with: gdata) as? [Any],
              let token = arr.first as? String, !token.isEmpty else { return nil }
        return token
    }

    private func runBotGuard(jsURL: String, globalName: String, program: String, identifier: String, deadline: Date) async -> String? {
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "themisBg")
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 438, height: 800), configuration: config)
        wv.alpha = 0
        webView = wv
        let html = """
        <html><head><script src="\(jsURL)"></script></head><body><script>
        (async () => {
          try {
            const bg = window["\(globalName)"];
            const vm = await bg.a(\\(programJSON(program)), () => {}, true, undefined, () => {}, [[], []]);
            const snapshot = await new Promise(res => vm.a({contentBinding: {c: \(identifierJSON(identifier)), e: 2}}, res, 2000));
            window.webkit.messageHandlers.themisBg.postMessage(snapshot);
          } catch (e) {
            window.webkit.messageHandlers.themisBg.postMessage("");
          }
        })();
        </script></body></html>
        """
        return await withCheckedContinuation { cont in
            continuation = cont
            wv.loadHTMLString(html, baseURL: URL(string: "https://www.youtube.com"))
            Task {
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
        if let c = continuation {
            continuation = nil
            c.resume(returning: (value?.isEmpty == false) ? value : nil)
        }
    }
}
