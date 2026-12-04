import AppIntents
import Foundation
import WidgetKit

/// Interactive widget controls. The widget play button used to be a
/// Link (themis://toggle-play), which opened the app. These AppIntents
/// run in place: the intent writes a command into the shared Keychain
/// and the app -- alive in the background for audio -- polls it and
/// acts, so the app never comes to the foreground. Each tap carries a
/// fresh nonce so a stale command is never executed twice.
/// The intents live in Shared so both the app and the widget extension
/// compile them; they touch only the Keychain (never Player, which is
/// app-only and would not compile in the extension).
enum WidgetCommand {
    static func send(_ name: String) {
        ThemisKeychain.saveCommand("\(name):\(UUID().uuidString)")
        WidgetCenter.shared.reloadAllTimelines()
    }
}

struct TogglePlayIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle Play"
    static var openAppWhenRun: Bool = false
    func perform() async throws -> some IntentResult {
        WidgetCommand.send("toggle-play")
        return .result()
    }
}

struct NextTrackIntent: AppIntent {
    static var title: LocalizedStringResource = "Next Track"
    static var openAppWhenRun: Bool = false
    func perform() async throws -> some IntentResult {
        WidgetCommand.send("next")
        return .result()
    }
}

struct PreviousTrackIntent: AppIntent {
    static var title: LocalizedStringResource = "Previous Track"
    static var openAppWhenRun: Bool = false
    func perform() async throws -> some IntentResult {
        WidgetCommand.send("previous")
        return .result()
    }
}

/// Tap-to-resume lockscreen widget: always plays the last track, never
/// toggles. The app's resume() plays when paused, restores the last
/// played song when nothing is loaded, and is a no-op when already
/// playing -- so a tap on the logo just plays.
struct ResumeLastIntent: AppIntent {
    static var title: LocalizedStringResource = "Play Last Track"
    static var openAppWhenRun: Bool = false
    func perform() async throws -> some IntentResult {
        WidgetCommand.send("resume-last")
        return .result()
    }
}
