import Foundation
import SwiftUI
import WebKit
import CryptoKit
import Observation
import Security

/// Per-user YouTube login (1.17ds): the phone resolves for itself, and a
/// signed-in account is far less likely to hit YouTube's bot-checks than
/// an anonymous request. Optional, never forced; the server proxy stays
/// the fallback either way. The server never sees these cookies -- they
/// live in the app's Keychain and are only sent from the phone.
@MainActor
@Observable
final class YouTubeAuth {
    static let shared = YouTubeAuth()

    private static let service = "app.themis.player.youtube"
    private static let account = "youtube-auth"
    // Bundle 188: modern Google sessions also carry the
    // __Secure-*PSID family; harvesting only the legacy five
    // can leave the signed WEB_REMIX tier with an incomplete
    // cookie set YouTube refuses (signed 0-for-40, build187).
    private static let wantedCookies = ["SID", "HSID", "SSID", "APISID", "SAPISID",
                                        "__Secure-1PSID", "__Secure-3PSID",
                                        "__Secure-1PAPISID", "__Secure-3PAPISID",
                                        "__Secure-1PSIDTS", "__Secure-3PSIDTS",
                                        "LOGIN_INFO"]

    /// The auth cookies harvested from the login WebView, keyed by name.
    private(set) var cookies: [String: String] = [:]
    /// When the sign-in was saved.
    private(set) var signedInDate: Date?

    var isSignedIn: Bool {
        (cookies["SAPISID"] != nil || cookies["__Secure-1PAPISID"] != nil)
            && !cookies.isEmpty
    }

    /// SAPISID value for SAPISIDHASH, legacy name first.
    private var sapisidValue: String? {
        cookies["SAPISID"] ?? cookies["__Secure-1PAPISID"]
    }

    var signedInDateText: String? {
        guard let signedInDate else { return nil }
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: signedInDate)
    }

    /// Cookies for youtubei requests: the auth cookies plus the static
    /// PREF/SOCS pair the anonymous path already sent.
    var cookieHeader: String? {
        guard isSignedIn else { return nil }
        let parts = cookies.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" } + ["PREF=hl=en&tz=UTC", "SOCS=CAI"]
        return parts.joined(separator: "; ")
    }

    /// SAPISIDHASH Authorization header, the way YouTube's own web
    /// client authenticates: SHA1 of "<timestamp> <SAPISID>".
    var authorizationHeader: String? {
        guard let sapisid = sapisidValue else { return nil }
        let ts = Int(Date().timeIntervalSince1970)
        let input = "\(ts) \(sapisid)"
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "SAPISIDHASH \(ts)_\(hex)"
    }

    /// SAPISIDHASH bound to a specific Origin (build 169 signed
    /// WEB_REMIX tier sends Origin https://music.youtube.com, and
    /// the hash YouTube checks is SHA1("<ts> <SAPISID> <origin>")).
    /// The search path above keeps its existing header untouched.
    func authorizationHeader(origin: String) -> String? {
        guard let sapisid = sapisidValue else { return nil }
        let ts = Int(Date().timeIntervalSince1970)
        let input = "\(ts) \(sapisid) \(origin)"
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "SAPISIDHASH \(ts)_\(hex)"
    }

    private init() { load() }


    // MARK: - Keychain

    private struct Stored: Codable {
        let cookies: [String: String]
        let date: Date
    }

    /// The access group can change when the app is re-signed -- the free cert
    /// is reissued every 7 days, and an unsigned IPA gets resigned by whatever
    /// tool installed it. An item pinned to the OLD group then fails to read
    /// and to write with errSecMissingEntitlement, which is how a signed-in
    /// YouTube account "went away" between launches while the app still said
    /// connected. Every access tries the shared group first, then the app's
    /// own default group, so the sign-in survives a re-sign.
    private static func baseQuery(group: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let group { query[kSecAttrAccessGroup as String] = group }
        return query
    }

    private static var groups: [String?] { [ThemisKeychain.accessGroup, nil] }

    private func load() {
        for group in Self.groups {
            var query = Self.baseQuery(group: group)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data,
                  let stored = try? JSONDecoder().decode(Stored.self, from: data) else { continue }
            cookies = stored.cookies
            signedInDate = stored.date
            return
        }
    }

    func save(cookies: [String: String]) {
        self.cookies = cookies
        self.signedInDate = Date()
        guard let data = try? JSONEncoder().encode(Stored(cookies: cookies, date: signedInDate ?? Date())) else { return }
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        for group in Self.groups {
            let query = Self.baseQuery(group: group)
            var status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
            if status == errSecItemNotFound {
                var add = query
                add.merge(attrs) { _, new in new }
                status = SecItemAdd(add as CFDictionary, nil)
                // Raced with another write into this group: update it instead.
                if status == errSecDuplicateItem {
                    status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
                }
            }
            if status == errSecSuccess { return }
        }
    }

    func signOut() {
        cookies = [:]
        signedInDate = nil
        for group in Self.groups {
            SecItemDelete(Self.baseQuery(group: group) as CFDictionary)
        }
        // Drop the WebView's YouTube/Google cookies too, so a later
        // sign-in starts clean.
        let store = WKWebsiteDataStore.default()
        store.httpCookieStore.getAllCookies { cookies in
            for cookie in cookies where cookie.domain.contains("youtube.com") || cookie.domain.contains("google.com") {
                store.httpCookieStore.delete(cookie)
            }
        }
    }

    // MARK: - Harvest

    /// Read the wanted cookies out of the login WebView's cookie store.
    /// Returns true when a SAPISID (a real sign-in) was found.
    func harvest() async -> Bool {
        let store = WKWebsiteDataStore.default()
        let all: [HTTPCookie] = await withCheckedContinuation { cont in
            store.httpCookieStore.getAllCookies { cont.resume(returning: $0) }
        }
        var found: [String: String] = [:]
        for cookie in all where Self.wantedCookies.contains(cookie.name) {
            if cookie.domain.contains("youtube.com") || cookie.domain.contains("google.com") {
                found[cookie.name] = cookie.value
            }
        }
        guard found["SAPISID"] != nil || found["__Secure-1PAPISID"] != nil else { return false }
        save(cookies: found)
        return true
    }
}

/// The YouTube sign-in sheet: a WebView on Google's sign-in page.
/// Cookies are harvested when a page finishes and from the Done
/// button; a SAPISID means the sign-in worked.
struct YouTubeLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var bridge = YouTubeLoginBridge()

    var body: some View {
        NavigationStack {
            YouTubeLoginWebView(bridge: bridge)
                .navigationTitle("Sign in with YouTube")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            Task {
                                if await YouTubeAuth.shared.harvest() { dismiss() }
                            }
                        }
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
        .onChange(of: bridge.signedIn) { _, signedIn in
            if signedIn { dismiss() }
        }
    }
}

@Observable
final class YouTubeLoginBridge {
    var signedIn = false
}

private struct YouTubeLoginWebView: UIViewRepresentable {
    var bridge: YouTubeLoginBridge

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.navigationDelegate = context.coordinator
        let url = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https://www.youtube.com/")!
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(bridge: bridge) }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var bridge: YouTubeLoginBridge
        init(bridge: YouTubeLoginBridge) { self.bridge = bridge }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                if await YouTubeAuth.shared.harvest() {
                    bridge.signedIn = true
                }
            }
        }
    }
}
