import Foundation

/// Bundle 178 feature flags (Excel 2026-12-25: "Scrap dj /
/// Let's make circle and blend").
///
/// DJ is flagged OFF, not deleted: every DJ surface (Home
/// card, miniplayer wave, player pill, DJ talk setting) checks
/// `djEnabled`, so rollback is flipping this one Bool and
/// rebuilding. The DJ engine code (DJView, DJVoice, set
/// coordinator, Brian TTS, and the shared audio-duck path)
/// stays untouched in 178 and is deleted in 179 only after
/// phone proof that nothing else broke -- in particular the
/// voice-note duck that shares the duck path.
enum FeatureFlags {
    static let djEnabled = false
    static let circleEnabled = true
    static let blendEnabled = true
}
