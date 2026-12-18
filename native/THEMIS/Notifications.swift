import Foundation
import Observation
import SwiftUI
import UIKit
import UserNotifications

/// Notification centre + follow/share alerts (build 113).
///
/// Root cause of "no notifications": there is no push anywhere in the
/// stack. No aps-environment entitlement (a free personal team cannot
/// enable the Push Notifications capability at all, so sideloaded
/// builds can never receive APNs), no device-token endpoint or APNs
/// sender on the server, and the only alerts that existed were local
/// notifications for unread *messages*, posted by the 30s in-app poll
/// -- so nothing fired while the app was suspended, and follows and
/// shared songs never alerted at all.
///
/// Best possible without a paid team, implemented here:
///  - a notification centre aggregating the three real server signals
///    (unread messages /social/unread, shared songs /social/recs,
///    new followers diffed from /social/me against a persisted seen
///    set; first run is a silent baseline, never a spam burst),
///  - the app-icon + Inbox-pill badge counts messages + new shares +
///    new followers (MessageBadges.extraBadge),
///  - local notifications for new follows/shares when a poll (in-app
///    30s, or BGAppRefreshTask while suspended -- see Shortcuts.swift)
///    sees them arrive, de-duplicated by persisted ids,
///  - the APNs code path ready for a paid team: PushRegistrar asks
///    iOS to register once notification permission is granted and
///    POSTs the token to /social/push-token. On a free team
///    registration simply fails (didFailToRegister...) and nothing
///    else changes; adding the aps-environment entitlement + a
///    server sender is then the only remaining step. The entitlement
///    is deliberately NOT in THEMIS.entitlements: free signing would
///    reject the whole build.
@MainActor
@Observable
final class NotificationCentre {
    static let shared = NotificationCentre()

    struct Item: Identifiable {
        enum Kind { case message, share, follow }
        let id: String
        let kind: Kind
        let title: String
        let body: String
        let isNew: Bool
        var track: Track? = nil
        var handle: String? = nil
    }

    private(set) var items: [Item] = []
    /// New shares + new followers (messages are MessageBadges.unread).
    private(set) var extraBadge = 0
    private(set) var loading = false

    private let defaults = UserDefaults.standard
    private enum Keys {
        static let seenFollowers = "notif.seenFollowers.v1"
        static let seenShares = "notif.seenShares.v1"
        static let notified = "notif.notified.v1"
        static let baselined = "notif.baselined.v1"
    }

    private init() {}

    /// Poll shares + followers, rebuild the centre, sync the badge,
    /// and banner anything genuinely new while backgrounded. Safe to
    /// call from the 30s MainTabs poll and from BGAppRefreshTask.
    func refresh() async {
        guard API.sessionToken() != nil else { return }
        loading = true
        defer { loading = false }
        async let recsCall = API.shared.recs()
        async let meCall = API.shared.socialMe()
        let recs = try? await recsCall
        let me = try? await meCall
        guard recs != nil || me != nil else { return }

        let baselined = defaults.bool(forKey: Keys.baselined)
        var seenFollowers = Set(defaults.stringArray(forKey: Keys.seenFollowers) ?? [])
        var seenShares = Set(defaults.stringArray(forKey: Keys.seenShares) ?? [])
        var notified = Set(defaults.stringArray(forKey: Keys.notified) ?? [])

        var built: [Item] = []
        // Messages: one row per sender with unread waiting.
        for (sender, count) in MessageBadges.shared.bySender.sorted(by: { $0.key < $1.key })
        where count > 0 {
            built.append(Item(id: "msg-\(sender)", kind: .message,
                              title: sender,
                              body: count == 1 ? "1 unread message"
                                               : "\(count) unread messages",
                              isNew: true, handle: sender))
        }
        // Shared songs sent to you.
        var newShares = 0
        for rec in recs?.inbox ?? [] {
            let isNew = baselined && !seenShares.contains(rec.id)
            if isNew {
                newShares += 1
                notifyOnce(id: "share-\(rec.id)", notified: &notified,
                           title: "\(displayNameOnly(rec.fromName)) shared a song",
                           body: "\(rec.track.title) — \(rec.track.artist)")
            }
            if !baselined { seenShares.insert(rec.id) }
            built.append(Item(id: "share-\(rec.id)", kind: .share,
                              title: "\(displayNameOnly(rec.fromName)) shared a song",
                              body: rec.note.isEmpty
                                  ? "\(rec.track.title) — \(rec.track.artist)"
                                  : rec.note,
                              isNew: isNew, track: rec.track,
                              handle: rec.fromHandle))
        }
        // Followers: diff against the persisted seen set.
        var newFollowers = 0
        let followers = me?.followersList ?? []
        for person in followers {
            let key = (person.handle ?? person.title).lowercased()
            let isNew = baselined && !seenFollowers.contains(key)
            if isNew {
                newFollowers += 1
                notifyOnce(id: "follow-\(key)", notified: &notified,
                           title: "New follower",
                           body: "\(person.title) started following you")
            }
            if !baselined { seenFollowers.insert(key) }
            if isNew {
                built.append(Item(id: "follow-\(key)", kind: .follow,
                                  title: "New follower",
                                  body: "\(person.title) started following you",
                                  isNew: true, handle: person.handle))
            }
        }

        if !baselined {
            defaults.set(true, forKey: Keys.baselined)
            defaults.set(Array(seenFollowers), forKey: Keys.seenFollowers)
            defaults.set(Array(seenShares), forKey: Keys.seenShares)
        }
        defaults.set(Array(notified.suffix(300)), forKey: Keys.notified)
        items = built
        extraBadge = newShares + newFollowers
        MessageBadges.shared.setExtraBadge(extraBadge)
    }

    /// Opening the centre marks shares/followers seen (messages keep
    /// their own read flow via the Inbox tab).
    func markSeen() async {
        async let recsCall = API.shared.recs()
        async let meCall = API.shared.socialMe()
        if let recs = try? await recsCall {
            var seen = Set(defaults.stringArray(forKey: Keys.seenShares) ?? [])
            seen.formUnion(recs.inbox.map(\.id))
            defaults.set(Array(seen), forKey: Keys.seenShares)
        }
        if let me = try? await meCall {
            var seen = Set(defaults.stringArray(forKey: Keys.seenFollowers) ?? [])
            seen.formUnion(me.followersList.map { ($0.handle ?? $0.title).lowercased() })
            defaults.set(Array(seen), forKey: Keys.seenFollowers)
        }
        defaults.set(true, forKey: Keys.baselined)
        extraBadge = 0
        MessageBadges.shared.setExtraBadge(0)
        items = items.map {
            Item(id: $0.id, kind: $0.kind, title: $0.title, body: $0.body,
                 isNew: $0.kind == .message, track: $0.track, handle: $0.handle)
        }
    }

    /// Local banner for a new follow/share, only while the app is not
    /// in the foreground (in-app, the badge + centre are the signal)
    /// and only once per event, ever.
    private func notifyOnce(id: String, notified: inout Set<String>,
                            title: String, body: String) {
        guard !notified.contains(id) else { return }
        notified.insert(id)
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.badge = NSNumber(value: MessageBadges.shared.totalBadge + 1)
        content.userInfo = ["themis": "notifications"]
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "themis-\(id)",
                                  content: content, trigger: nil))
    }
}

/// APNs registration, ready for a paid team (see header). Harmless on
/// free signing: iOS calls didFailToRegisterForRemoteNotifications
/// and we log and move on.
enum PushRegistrar {
    static func registerIfAuthorized() {
        Task { @MainActor in
            let settings = await UNUserNotificationCenter.current()
                .notificationSettings()
            guard settings.authorizationStatus == .authorized
                    || settings.authorizationStatus == .provisional else { return }
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    static func didRegister(deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { await API.shared.registerPushToken(hex, platform: "ios") }
    }
}

struct NotificationsView: View {
    @State private var centre = NotificationCentre.shared
    @State private var badges = MessageBadges.shared

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                if centre.items.isEmpty && !centre.loading {
                    Text("Nothing yet. Messages, shared songs and new followers land here.")
                        .foregroundStyle(Theme.dim)
                        .padding(.horizontal, 16).padding(.top, 32)
                }
                ForEach(centre.items) { item in
                    row(item)
                }
                Text("Alerts arrive while THEMIS is running or playing, and on background refresh. Instant push needs a paid Apple team — the code path is ready for it.")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim)
                    .padding(.horizontal, 16).padding(.top, 24)
            }.padding(.vertical, 16)
        }
        .screenBackground()
        .navigationTitle("Notifications").navigationBarTitleDisplayMode(.inline)
        .pushedDetailChrome()
        .task {
            await badges.refresh()
            await centre.refresh()
            await centre.markSeen()
        }
        .refreshable {
            await badges.refresh()
            await centre.refresh()
        }
    }

    @ViewBuilder private func row(_ item: NotificationCentre.Item) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Theme.surface).frame(width: 40, height: 40)
                Image(systemName: icon(item.kind))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.text).lineLimit(1)
                Text(item.body).font(.system(size: 13))
                    .foregroundStyle(Theme.dim).lineLimit(2)
            }
            Spacer()
            if item.isNew {
                Circle().fill(Color.white).frame(width: 8, height: 8)
                    .accessibilityLabel("New")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            if let track = item.track { Player.shared.playSingle(track) }
        }
        .accessibilityIdentifier("notification-\(item.id)")
    }

    private func icon(_ kind: NotificationCentre.Item.Kind) -> String {
        switch kind {
        case .message: return "bubble.left.fill"
        case .share: return "music.note"
        case .follow: return "person.fill.badge.plus"
        }
    }
}
