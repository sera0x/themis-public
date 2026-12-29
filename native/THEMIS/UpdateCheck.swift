import SwiftUI
import Observation
import UIKit

/// Update popup (build 205, Excel approved Dec 29). On launch only --
/// never on foreground -- fetch the server manifest no-cache and, if
/// it names a newer iOS build than this install, offer it once:
/// Update opens the manifest's IPA link, Later snoozes that build
/// for 24 hours (a newer build than the snoozed one asks again at
/// once). Settings has a manual check that ignores the snooze.
/// Offline / bad manifest: launch check fails silent, manual check
/// says it could not check (never a false "up to date").
@MainActor
@Observable
final class UpdateChecker {
    static let shared = UpdateChecker()

    struct Available: Identifiable {
        let version: String
        let build: Int
        let url: URL
        let notes: String?
        var id: Int { build }
        var message: String {
            var text = "THEMIS \(version) (build \(build)) is available."
            if let notes, !notes.isEmpty {
                text += "\n\(notes)"
            }
            return text
        }
    }

    enum ManualResult {
        case available(Available)
        case upToDate
        case failed
    }

    /// Set by the launch check; RootView presents the popup.
    private(set) var pending: Available?

    private static let snoozedBuildKey = "updateCheck.snoozedBuild"
    private static let snoozedAtKey = "updateCheck.snoozedAt"
    private static let snoozeSeconds: TimeInterval = 24 * 60 * 60

    private init() {}

    var currentBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }

    /// Launch check: non-blocking, silent on any failure or snooze.
    func checkOnLaunch() async {
        if case .available(let update) = await fetch(manual: false) {
            pending = update
        }
    }

    /// Settings check: explicit tap, so the snooze does not apply.
    func checkManually() async -> ManualResult {
        await fetch(manual: true)
    }

    private func fetch(manual: Bool) async -> ManualResult {
        guard let manifestURL = URL(string: "https://playthemis.xyz/static/update.json") else {
            return .failed
        }
        var request = URLRequest(url: manifestURL)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.timeoutInterval = 10

        struct Manifest: Decodable {
            struct IOS: Decodable {
                let version: String
                let build: Int
                let url: String
            }
            let ios: IOS
            let notes: String?
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                return .failed
            }
            let manifest = try JSONDecoder().decode(Manifest.self, from: data)
            guard manifest.ios.build > currentBuild else {
                return .upToDate
            }
            guard let downloadURL = URL(string: manifest.ios.url,
                                        relativeTo: manifestURL)?.absoluteURL,
                  downloadURL.scheme == "https" || downloadURL.scheme == "http" else {
                return .failed
            }
            let update = Available(version: manifest.ios.version,
                                   build: manifest.ios.build,
                                   url: downloadURL,
                                   notes: manifest.notes)
            if !manual && isSnoozed(build: update.build) {
                return .upToDate
            }
            return .available(update)
        } catch {
            return .failed
        }
    }

    private func isSnoozed(build: Int) -> Bool {
        let defaults = UserDefaults.standard
        // A build newer than the snoozed one asks again immediately.
        guard defaults.integer(forKey: Self.snoozedBuildKey) >= build else {
            return false
        }
        let snoozedAt = defaults.double(forKey: Self.snoozedAtKey)
        return snoozedAt > 0
            && Date().timeIntervalSince1970 - snoozedAt < Self.snoozeSeconds
    }

    /// Later: remember this build + time, ask again after 24 hours
    /// (or sooner if an even newer build appears).
    func snooze(_ update: Available) {
        let defaults = UserDefaults.standard
        defaults.set(update.build, forKey: Self.snoozedBuildKey)
        defaults.set(Date().timeIntervalSince1970, forKey: Self.snoozedAtKey)
        if pending?.build == update.build {
            pending = nil
        }
    }

    /// Update: open the manifest link. Snoozed too, so returning to
    /// the app after tapping Update does not re-pop the same build;
    /// if the install did not happen it asks again in 24 hours.
    func open(_ update: Available) {
        snooze(update)
        UIApplication.shared.open(update.url)
    }
}
