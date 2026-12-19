import BackgroundTasks
import UIKit
import UserNotifications

/// Home Screen quick actions (long-press the THEMIS icon), Apple Music
/// style: the song that is playing can be liked straight from the Home
/// Screen, plus Play, Search and Liked Songs.
enum ShortcutCenter {
    enum Kind: String {
        case play = "com.themis.play"
        case like = "com.themis.like"
        case search = "com.themis.search"
        case liked = "com.themis.liked"
    }

    /// Rebuild the Home Screen menu for the track that is playing now.
    /// Called when the current track changes and when its liked state
    /// flips, so the Like action always names the right song and the
    /// right state (Add / Remove).
    @MainActor
    static func update() {
        var items: [UIApplicationShortcutItem] = [
            UIApplicationShortcutItem(type: Kind.play.rawValue,
                localizedTitle: "Play",
                localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: "play.fill"),
                userInfo: nil),
        ]
        if let track = Player.shared.current, let videoId = track.videoId {
            let liked = LibraryState.shared.isLiked(track)
            items.append(UIApplicationShortcutItem(
                type: Kind.like.rawValue,
                localizedTitle: liked ? "Remove from Liked Songs" : "Add to Liked Songs",
                localizedSubtitle: "\(track.title) \u{2022} \(track.artist)",
                icon: UIApplicationShortcutIcon(systemImageName: liked ? "heart.slash.fill" : "heart.fill"),
                userInfo: ["videoId": videoId as NSString]))
        }
        items.append(UIApplicationShortcutItem(type: Kind.search.rawValue,
            localizedTitle: "Search",
            localizedSubtitle: nil,
            icon: UIApplicationShortcutIcon(systemImageName: "magnifyingglass"),
            userInfo: nil))
        items.append(UIApplicationShortcutItem(type: Kind.liked.rawValue,
            localizedTitle: "Liked Songs",
            localizedSubtitle: nil,
            icon: UIApplicationShortcutIcon(systemImageName: "heart.fill"),
            userInfo: nil))
        UIApplication.shared.shortcutItems = items
    }

    /// Run the action the user picked on the Home Screen.
    @MainActor
    static func handle(_ item: UIApplicationShortcutItem) {
        guard let kind = Kind(rawValue: item.type) else { return }
        switch kind {
        case .play:
            Player.shared.resume()
        case .like:
            Task {
                // Cold launch: the last-played track may still be
                // restoring. Wait briefly for it, then like it.
                for _ in 0..<20 where Player.shared.current == nil {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                if let track = Player.shared.current {
                    await LibraryState.shared.toggleLike(track)
                    update()
                }
            }
        case .search:
            Navigation.shared.tab = .search
        case .liked:
            Navigation.shared.tab = .library
        }
    }
}

/// Receives the Home Screen quick action, whether the app was already
/// running or the tap cold-launched it.
final class AppDelegate: NSObject, UIApplicationDelegate,
                         UNUserNotificationCenterDelegate {
    /// BGAppRefreshTask id; must match Info.plist
    /// BGTaskSchedulerPermittedIdentifiers.
    static let refreshTaskId = "app.themis.player.refresh"

    /// Background refresh is the closest thing to push a free-team
    /// sideload can get (APNs needs the paid Push capability):
    /// iOS wakes the app opportunistically, we poll unread/shares/
    /// followers and post local banners for anything new. Timing is
    /// iOS's choice -- minutes to hours -- never instant.
    private func registerBackgroundRefresh() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.refreshTaskId, using: nil) { task in
            guard let task = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false); return
            }
            Self.scheduleBackgroundRefresh()
            let work = Task { @MainActor in
                await MessageBadges.shared.refresh()
                await NotificationCentre.shared.refresh()
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
        Self.scheduleBackgroundRefresh()
    }

    static func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskId)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    // APNs callbacks: live code path for a paid team. On free
    // signing registration fails and we just log it.
    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushRegistrar.didRegister(deviceToken: deviceToken)
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NSLog("THEMIS push registration unavailable (free team?): %@", "\(error)")
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Foreground presentation + tap routing for local banners.
        // Without a delegate, a notification posted while the app
        // was active showed nothing at all.
        UNUserNotificationCenter.current().delegate = self
        registerBackgroundRefresh()
        PushRegistrar.registerIfAuthorized()
        if let item = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem {
            Task { @MainActor in ShortcutCenter.handle(item) }
            return false
        }
        return true
    }

    func application(_ application: UIApplication,
                     performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        Task { @MainActor in ShortcutCenter.handle(shortcutItem) }
        completionHandler(true)
    }

    /// A banner that lands while THEMIS is open still shows --
    /// unless the listener is already looking at the inbox/chat it
    /// is about, where it would only cover the message itself.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler:
            @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        Task { @MainActor in
            let nav = Navigation.shared
            if nav.tab == .inbox || nav.chatPushed {
                completionHandler([.badge])
            } else {
                completionHandler([.banner, .sound, .badge])
            }
        }
    }

    /// Tapping a banner lands on what it is about: messages open
    /// the inbox, shares/followers open Notifications.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let route = response.notification.request.content
            .userInfo["themis"] as? String
        Task { @MainActor in
            if route == "inbox" {
                Navigation.shared.tab = SocialGate.shared.revealed ? .inbox : .you
            } else {
                Navigation.shared.tab = .you
                Navigation.shared.showNotifications = true
            }
            completionHandler()
        }
    }

    /// iOS woke the app because a background download finished (or
    /// needs attention). Hand the event to the store: recreating the
    /// session with the same identifier is what makes iOS replay the
    /// pending delegate callbacks, so the finished file gets marked
    /// downloaded instead of lost.
    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        if identifier == DownloadStore.backgroundIdentifier {
            Task { @MainActor in
                DownloadStore.shared.handleBackgroundEvents(completionHandler: completionHandler)
            }
        } else {
            completionHandler()
        }
    }
}
