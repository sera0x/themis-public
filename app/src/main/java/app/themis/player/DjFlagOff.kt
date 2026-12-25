package app.themis.player

// Bundle178 prep (2026-12-25): DJ scrap, flag-off stage.
// Excel order: "Scrap dj / Let's make circle and blend".
// SPEC safety rule: feature-flag OFF first in 178, delete code in
// 179 after phone proof nothing else broke. Rollback = flip flag.
// So this file deletes NOTHING: DJVoice.kt, DjPools.kt, DjScreen,
// DjSession, rememberDjSwitch and Api.djTalkMode all stay compiled.
//
// Counted DJ surfaces this flag gates (176 tree, MainActivity.kt):
//   1. Home DJ card          item(key="dj")  ~line 5805, testTag
//                            home_dj_button -> replaced by Circle card
//   2. DJ screen route       Dest.DJ -> DjScreen  ~line 3377
//   3. Miniplayer DJ wave    DjSession.pillUnlocked && onDjSwitch
//                            ~line 3826, testTag mini_dj_btn
//   4. Full-player DJ pill   DjSession.pillUnlocked  ~line 13114,
//                            testTag np_dj_btn
//   5. DJ Switch pill        inside DjScreen, testTag dj_switch
//                            (unreachable once route is gated)
//   6. Settings DJ talk      Off/Less/Normal chips ~line 11414,
//                            testTags settings_dj_talk_<mode>
//   7. Root DjSetWatcher + rootDjSwitch wiring ~lines 3181-3195
//                            (commentary watcher; gate the call)
//   8. Explicit-play session end  DjSession.endSession() ~line 2916
//                            (harmless when never armed; gate anyway
//                            so 179 deletion is a pure removal)
//   9. DJVoice (Brian TTS + duck)  DJVoice.kt, 387 lines
//  10. DjPools (pools/mini-sets)   DjPools.kt, 372 lines
//      KEEP the pool logic: Blend + queue reuse candidate pools
//      (SPEC section 1). 179 renames internals, does not delete.
//  11. Api.djTalkMode pref         Api.kt ~line 941 (keep pref key;
//      deleting it in 179 is a no-op for old installs)
//  12. AutoMix subtitle copy       "DJ blend into the next song"
//      MainActivity ~line 11401 -> reword, AutoMix itself stays.
//
// Wiring: patches/02-dj-flag-off.patch applies gates 1-8 + 12.
// Phone-proven: 0. After flag-off, test voice-note duck: the duck
// path in DJVoice/AudioFocusResume is shared (SPEC section 1).

object ThemisFlags {
    /** DJ scrapped 2026-12-25. False hides every surface above.
     *  Do not flip back on without Excel's word: DJ is a killed
     *  lane, not a paused one. */
    const val DJ_ENABLED = false

    /** Circle (shared listening, host-only control). Server routes
     *  deployed live bundle179 (Redis room, SSE+poll, health200,
     *  smoke create/join/state/suggest/like/leave). 2-phone proof
     *  still owed -- phone-proven 0. */
    const val CIRCLE_ENABLED = true

    /** Blend 25+25 daily playlist. Server deployed bundle179
     *  (Postgres blends/blend_invites + kind=blend playlist,
     *  lazy daily regen). Invite landing /b/{code} live.
     *  2-account proof still owed -- phone-proven 0. */
    const val BLEND_ENABLED = true
}
