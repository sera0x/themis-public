import Foundation
import Observation
import UIKit
import UserNotifications

/// GET /social/unread payload: {unread, by_sender, latest}. Decoded
/// tolerantly (the server lane builds this in parallel): the latest
/// message accepts the chat endpoints' from/text/ts spellings plus
/// sender/body/display_name, and a malformed by_sender/latest never
/// sinks the count itself.
struct UnreadState: Decodable {
    struct Latest: Decodable {
        let from: String?
        let text: String?
        let ts: String?

        enum CodingKeys: String, CodingKey {
            case from, sender, handle
            case displayName = "display_name"
            case text, body, ts
            case createdAt = "created_at"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            from = try c.decodeIfPresent(String.self, forKey: .from)
                ?? c.decodeIfPresent(String.self, forKey: .sender)
                ?? c.decodeIfPresent(String.self, forKey: .handle)
                ?? c.decodeIfPresent(String.self, forKey: .displayName)
            text = try c.decodeIfPresent(String.self, forKey: .text)
                ?? c.decodeIfPresent(String.self, forKey: .body)
            ts = try c.decodeIfPresent(String.self, forKey: .ts)
                ?? c.decodeIfPresent(String.self, forKey: .createdAt)
        }

        /// Identity for de-duplicating local notifications.
        var key: String { (ts ?? "") + "|" + (from ?? "") + "|" + (text ?? "") }
    }

    let unread: Int
    let bySender: [String: Int]
    let latest: Latest?

    enum CodingKeys: String, CodingKey {
        case unread, count
        case bySender = "by_sender"
        case latest
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        unread = try c.decodeIfPresent(Int.self, forKey: .unread)
            ?? c.decodeIfPresent(Int.self, forKey: .count) ?? 0
        var senders: [String: Int] = [:]
        if let dict = try? c.decode([String: Int].self, forKey: .bySender) {
            senders = dict
        }
        bySender = senders
        latest = (try? c.decodeIfPresent(Latest.self, forKey: .latest)) ?? nil
    }
}

/// Unread-message badges: the numbered bubble on the Inbox pill tab,
/// the app-icon badge, and local notifications. There is no APNs
/// entitlement/key, so nothing here fakes push: counts come from
/// polling GET /social/unread (MainTabs, 30s, alongside the gate poll)
/// and a local notification fires only when a poll sees the count rise
/// while the app is backgrounded/inactive but still alive (e.g. music
/// playing). If iOS has suspended the app, the badge simply catches up
/// on the next foreground refresh.
///
/// Permission is asked only in context -- the inbox revealing during
/// use, the first new unread arriving in the foreground, or opening
/// the inbox -- never as cold-launch spam. The first fetch after
/// launch is a silent baseline: old unread sets the badge but prompts
/// and banners nothing.
///
/// UITest override: -THEMIS_FORCE_UNREAD=<n> pins the count for badge
/// screenshots (pair with -THEMIS_FORCE_SOCIAL_SHOWN so the Inbox tab
/// exists). Opening the inbox clears it, proving the clear path; no
/// server calls or permission prompts happen in forced mode.
@MainActor
@Observable
final class MessageBadges {
    static let shared = MessageBadges()

    private(set) var unread = 0
    private(set) var bySender: [String: Int] = [:]
    /// Per-sender unread captured BEFORE markRead cleared it, so the
    /// inbox rows can show their white badges for this visit while
    /// the pill/app badges already cleared. Cleared on leaving the
    /// inbox tab; in-memory only, never a stale next-launch badge.
    private(set) var capturedBySender: [String: Int] = [:]

    func captureBySender(_ dict: [String: Int]) {
        for (sender, count) in dict where count > 0 {
            capturedBySender[sender] = max(capturedBySender[sender] ?? 0, count)
        }
    }

    func clearCapturedBySender() { capturedBySender = [:] }
    private(set) var latest: UnreadState.Latest?

    /// New shares + new followers, owned by NotificationCentre.
    /// The pill and app-icon badges count messages + extras: a
    /// shared song or a new follower must badge exactly like a
    /// message (build 113; before, only messages ever badged).
    private(set) var extraBadge = 0
    var totalBadge: Int { unread + extraBadge }
    func setExtraBadge(_ n: Int) {
        guard extraBadge != max(0, n) else { return }
        extraBadge = max(0, n)
        syncAppIconBadge()
    }

    /// Bubble text: the count, capped at 99+.
    var badgeText: String { totalBadge > 99 ? "99+" : "\(totalBadge)" }

    private let forcedUnread: Int?
    private var forcedCleared = false
    private var hasBaseline = false
    private var lastNotifiedKey: String?

    /// Live permission state, for the Settings / Notifications rows.
    /// Before build 119 nothing exposed it and Settings had no
    /// notification row at all: one "Don't Allow" (or a prompt
    /// swallowed during install churn) meant never asked again and
    /// no in-app path to turn banners on.
    private(set) var permissionStatus: UNAuthorizationStatus = .notDetermined
    private var permissionRequestInFlight = false

    var notificationsOn: Bool {
        permissionStatus == .authorized
            || permissionStatus == .provisional
            || permissionStatus == .ephemeral
    }

    private init() {
        forcedUnread = Self.parseForcedUnread(ProcessInfo.processInfo.arguments)
        if let forcedUnread { unread = forcedUnread }
        Task { await refreshPermissionStatus() }
    }

    func refreshPermissionStatus() async {
        let settings = await UNUserNotificationCenter.current()
            .notificationSettings()
        permissionStatus = settings.authorizationStatus
        if notificationsOn { syncAppIconBadge() }
    }

    /// Explicit tap on the Settings / Notifications row:
    /// notDetermined asks, denied opens iOS Settings (the only place
    /// a denial can be undone), granted just re-checks.
    func requestPermission() {
        Task {
            await refreshPermissionStatus()
            switch permissionStatus {
            case .notDetermined:
                await askPermission()
            case .denied:
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    await UIApplication.shared.open(url)
                }
            default:
                break
            }
        }
    }

    private func askPermission() async {
        guard forcedUnread == nil, !permissionRequestInFlight else { return }
        permissionRequestInFlight = true
        defer { permissionRequestInFlight = false }
        let granted = (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        // Persisted only after the prompt was actually presented and
        // answered -- never burned before the result.
        UserDefaults.standard.set(true, forKey: "notif.permissionAsked.v1")
        await refreshPermissionStatus()
        if granted {
            syncAppIconBadge()
            // APNs path, ready for a paid team; fails silently
            // on free signing (see Notifications.swift header).
            PushRegistrar.registerIfAuthorized()
            // The unread that prompted the ask banners now that it
            // can, instead of being silently consumed by the prompt.
            if unread > 0, Navigation.shared.tab != .inbox,
               !Navigation.shared.chatPushed {
                postLocalNotification()
            }
        }
    }

    private static func parseForcedUnread(_ args: [String]) -> Int? {
        for (index, arg) in args.enumerated() {
            if arg.hasPrefix("-THEMIS_FORCE_UNREAD=") {
                return max(0, Int(arg.dropFirst("-THEMIS_FORCE_UNREAD=".count)) ?? 0)
            }
            if arg == "-THEMIS_FORCE_UNREAD", index + 1 < args.count {
                return max(0, Int(args[index + 1]) ?? 0)
            }
        }
        return nil
    }

    /// Poll once. Called on launch, every 30s in MainTabs, on scene
    /// becoming active, and on tab change. A failed fetch (offline,
    /// endpoint not deployed yet) keeps the last known count.
    func refresh() async {
        if let forcedUnread {
            if !forcedCleared { unread = forcedUnread }
            syncAppIconBadge()
            return
        }
        guard let state = try? await API.shared.unread() else {
            // Fetch failed: keep the count, but re-sync the app-icon
            // badge -- permission may have been granted in Settings
            // since the last successful poll, and the icon badge
            // silently no-opped before the grant.
            syncAppIconBadge()
            return
        }
        apply(state)
    }

    private func apply(_ state: UnreadState) {
        let previous = unread
        unread = max(0, state.unread)
        bySender = state.bySender
        latest = state.latest
        syncAppIconBadge()
        guard hasBaseline else {
            // First fetch: badge the old unread, no banner for
            // messages that arrived before this launch. But unread
            // already waiting IS the permission context -- without
            // asking here, a user who never opens the inbox never
            // gets banners or an app-icon badge.
            hasBaseline = true
            if unread > 0, UIApplication.shared.applicationState == .active {
                requestPermissionIfNeeded()
            }
            return
        }
        guard unread > previous else { return }
        // Viewing the inbox/chat: the message is already on screen,
        // markRead owns it, and no banner is burned or shown.
        if Navigation.shared.tab == .inbox || Navigation.shared.chatPushed {
            return
        }
        // Foreground or background, a genuinely new unread banners
        // (the delegate's willPresent shows it in-app too). If
        // permission was never asked, this is the ask moment; the
        // event is NOT marked notified until a banner is actually
        // delivered, so granting later still banners it.
        requestPermissionIfNeeded()
        postLocalNotification()
    }

    /// Opening the Inbox tab / ChatView: clear at once, tell the
    /// server, and drop delivered message notifications. If the POST
    /// fails, re-fetch so the badge returns to the server's truth.
    func markRead() async {
        if forcedUnread != nil { forcedCleared = true }
        let hadUnread = unread > 0
        captureBySender(bySender)
        unread = 0
        bySender = [:]
        syncAppIconBadge()
        clearDeliveredMessageNotifications()
        guard forcedUnread == nil else { return }
        do {
            try await API.shared.markRead()
        } catch {
            if hadUnread { await refresh() }
        }
    }

    /// The inbox just revealed during use (first message / new
    /// follow): a contextual moment to ask for permission.
    func noteInboxRevealed() { requestPermissionIfNeeded() }

    /// The user opened the inbox: same contextual ask.
    func noteInboxOpened() { requestPermissionIfNeeded() }

    /// Contextual ask (inbox reveal/open, first unread, first
    /// MainTabs appearance after sign-in). The system status is the
    /// gate, not a one-shot flag: a prompt swallowed during install
    /// churn leaves status notDetermined, and the next context asks
    /// again instead of never.
    func requestPermissionIfNeeded() {
        guard forcedUnread == nil else { return }
        Task {
            await refreshPermissionStatus()
            if permissionStatus == .notDetermined {
                await askPermission()
            }
        }
    }

    /// App-icon badge. Silently no-ops until badge permission is
    /// granted; re-synced after the grant and on every count change.
    private func syncAppIconBadge() {
        UNUserNotificationCenter.current().setBadgeCount(totalBadge) { _ in }
    }

    /// Banner with the sender as title and the message as body.
    /// Marked notified ONLY after iOS accepts the request while
    /// authorized: before build 119 the key was burned first, so a
    /// message that arrived while permission was off could never
    /// banner later, even after granting.
    private func postLocalNotification() {
        let key = latest?.key ?? "unread-\(unread)"
        guard key != lastNotifiedKey else { return }
        let title = Self.nonEmpty(latest?.from) ?? "THEMIS"
        let body = Self.nonEmpty(latest?.text)
            ?? (unread == 1 ? "You have 1 unread message"
                            : "You have \(unread) unread messages")
        let badge = totalBadge
        let thread = Self.nonEmpty(latest?.from)
        Task { @MainActor in
            await refreshPermissionStatus()
            guard notificationsOn else { return } // not burned
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            content.badge = NSNumber(value: badge)
            if let thread { content.threadIdentifier = thread }
            content.userInfo = ["themis": "inbox"]
            // Stable identifier (hashValue is seeded per launch, so
            // the same message got a new id every relaunch).
            let request = UNNotificationRequest(
                identifier: "themis-message-" + String(key.prefix(100)),
                content: content, trigger: nil)
            do {
                try await UNUserNotificationCenter.current().add(request)
                lastNotifiedKey = key
            } catch {
                // Not delivered, not burned: next poll retries.
            }
        }
    }

    private func clearDeliveredMessageNotifications() {
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { delivered in
            let ids = delivered.map(\.request.identifier)
                .filter { $0.hasPrefix("themis-message-") }
            if !ids.isEmpty {
                center.removeDeliveredNotifications(withIdentifiers: ids)
            }
        }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}
