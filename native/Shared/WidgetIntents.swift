import AppIntents
import Foundation
import WidgetKit

/// Interactive widget controls (build 111). Root cause of "every tap
/// opens the app": the controls were themis:// Links, and these
/// intents had openAppWhenRun = true with a Keychain command the app
/// only drained on launch. Now they conform to AudioPlaybackIntent:
/// iOS runs perform() in the APP process in the background (launching
/// it silently if killed, audio background mode), openAppWhenRun =
/// false, and perform() drives Player.shared directly -- no UI, no
/// Keychain round-trip, no double-fire from the poll drain. The
/// Keychain command path stays only as the widget-extension compile
/// fallback (the extension needs the intent types for Button(intent:)
/// but never runs them) and for any stale command already written. Each tap carries a fresh nonce so a stale command
/// is never executed twice, and a Unix timestamp so a command left
/// over from a previous session (tapped while the app was dead, then
/// the app opened later on its own) is ignored after ~60s instead of
/// firing on next launch and auto-playing. Format: "<name>:<nonce>:<ts>".
/// The intents live in Shared so both the app and the widget extension
/// compile them; they touch only the Keychain (never Player, which is
/// app-only and would not compile in the extension).
enum WidgetCommand {
    static func send(_ name: String) {
        let ts = Int(Date().timeIntervalSince1970)
        ThemisKeychain.saveCommand("\(name):\(UUID().uuidString):\(ts)")
        // Optimistic flip: reloadAllTimelines alone re-rendered the
        // OLD snapshot, so the play/pause glyph never changed until
        // the app drained the command and republished (never, if the
        // app was dead). Flip the stored snapshot now; the app's
        // publishNowPlaying overwrites it with the truth on drain,
        // and the provider's stale check flips it back if no drain
        // ever comes. next/previous cannot know the next track, so
        // they leave the snapshot alone.
        // Bundle203: optimistic heart flip, same pattern.
        if name == "toggle-like", var snap = NowPlayingSnapshot.load() {
            snap.isLiked = !(snap.isLiked ?? false)
            NowPlayingSnapshot.save(snap)
        }
        if name == "toggle-play" || name == "resume-last",
           var snap = NowPlayingSnapshot.load() {
            snap.position = snap.estimatedPosition
            snap.isPlaying = name == "resume-last" ? true : !snap.isPlaying
            snap.updatedAt = Date()
            NowPlayingSnapshot.save(snap)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }
}

struct TogglePlayIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Toggle Play"
    static var openAppWhenRun: Bool = false
    func perform() async throws -> some IntentResult {
        #if THEMIS_APP
        await MainActor.run { Player.shared.toggleOrResumeLast() }
        #else
        WidgetCommand.send("toggle-play")
        #endif
        return .result()
    }
}

struct NextTrackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Next Track"
    static var openAppWhenRun: Bool = false
    func perform() async throws -> some IntentResult {
        #if THEMIS_APP
        await MainActor.run { Player.shared.widgetNext() }
        #else
        WidgetCommand.send("next")
        #endif
        return .result()
    }
}

struct PreviousTrackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Previous Track"
    static var openAppWhenRun: Bool = false
    func perform() async throws -> some IntentResult {
        #if THEMIS_APP
        await MainActor.run { Player.shared.widgetPrevious() }
        #else
        WidgetCommand.send("previous")
        #endif
        return .result()
    }
}

/// Tap-to-resume lockscreen widget: always plays the last track, never
/// toggles. The app's resume() plays when paused, restores the last
/// played song when nothing is loaded, and is a no-op when already
/// playing -- so a tap on the logo just plays.
struct ResumeLastIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Play Last Track"
    static var openAppWhenRun: Bool = false
    func perform() async throws -> some IntentResult {
        #if THEMIS_APP
        await MainActor.run { Player.shared.resume() }
        #else
        WidgetCommand.send("resume-last")
        #endif
        return .result()
    }
}

/// Bundle203: widget/lockscreen heart. AudioPlaybackIntent so
/// iOS runs it in the app process in the background (no app
/// open), toggling Liked Songs for the current track -- the
/// Spotify lockscreen heart, on the surface iOS lets us own.
/// The system Now Playing heart is MPRemoteCommandCenter
/// likeCommand (Player.registerRemoteCommands).
struct ToggleLikeIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Like"
    static var openAppWhenRun: Bool = false
    func perform() async throws -> some IntentResult {
        #if THEMIS_APP
        await MainActor.run {
            if let track = Player.shared.current {
                Task { await LibraryState.shared.toggleLike(track) }
            }
        }
        #else
        WidgetCommand.send("toggle-like")
        #endif
        return .result()
    }
}
