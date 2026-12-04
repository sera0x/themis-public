# THEMIS — pending work for Claude (2026-12-04)

Repo: `sera0x/themis-mobile`, branch `native`, HEAD `715b698` (1.17cu, build 124).
Server: `/root/algo` (NOT a git repo — live files only). iOS app: `/root/algo/mobile/native/`.

## How to build / sign (do not change)
- Push to `native` triggers GitHub Actions `ios-native.yml` (macos-15, XcodeGen).
  Download: `gh run download <run> -n themis-native-ipa` from inside the repo.
- Sign with zsign (Chengdu cert, Team A9HAF6NT6S, valid to 2027-11-01):
  `/tmp/zsign-bin/zsign -k /tmp/chengdu/chengdu.p12 -p NexCerts -m /tmp/chengdu/chengdu.mobileprovision -b com.cd-rail.zhct`
  NEVER `-E`. Verify 5 appex. versionCode lives in `android/app/build.gradle` (format `versionCode N`, no `=`).
- The app is sideloaded (free signing, no App Groups). Keychain sharing is the
  widget channel: group `A9HAF6NT6S.com.cd-rail.zhct` (derived at runtime now),
  service `app.themis.player.nowplaying`.

## OPEN — 1. Home screen widget is STILL pure white (not fixed by 1.17ct)
User's phone (iPhone 11, iOS 26.5, 3G): the THEMIS home-screen widget shows a
white art box + white play circle, with correct title/artist ("Spend Money Lie"
by fakemink, PLAYING). The lock-screen player DOES show art. The widget never
renders its view at all (a nil Keychain read would still draw "Nothing playing"
in a dark box). 1.17ct already applied: Keychain items are
`kSecAttrAccessibleAfterFirstUnlock`, Team prefix derived at runtime via a probe
item, `getTimeline` is Keychain-only and never waits on the network, all
Keychain failures NSLog their status. Verified in the signed 1.17cs IPA:
bundle IDs correct (appex = com.cd-rail.zhct.widgets), entitlements embedded,
Chengdu profile is wildcard A9HAF6NT6S.* covering widget + keychain group,
`.containerBackground(for: .widget)` present, `themis` URL scheme registered,
Keychain helper already update-or-add. What is still unknown: does the
extension even launch (check Analytics Data for THEMISWidgets-*.ips crash or
JetsamEvent memory kill), and what Keychain status the new logging produces
(-34018 missing entitlement, -25300 not found, -25308 locked). The App Group
entitlement (`group.app.themis.player`) is in both .entitlements files but NOT
in the Chengdu provisioning profile, so App Groups silently do nothing.
Files: `native/THEMISWidgets/THEMISWidgets.swift`, `native/Shared/NowPlayingShared.swift`,
`native/THEMISWidgets/THEMISWidgets.entitlements`, `native/THEMIS/THEMIS.entitlements`.

## OPEN — 2. Lockscreen ANIMATED art (motion covers)
Static art is fixed (1.17cu clears the artwork key when a track has none).
Animated art (`MPNowPlayingInfoProperty1x1AnimatedArtwork` /
`MPNowPlayingInfoProperty3x4AnimatedArtwork` via `MPMediaItemAnimatedArtwork`,
Player.swift ~:1790) still needs verification: a track without a motion cover
must not inherit the previous song's animation. `loadAnimatedArtwork` is only
called from `setCurrentItem`; `clearStaleAnimatedArtwork()` runs in
`loadCurrent`. Re-investigate; never defend the code.

## OPEN — 3. Lyrics translations + meanings
`API.lyrics` returns line-level timing only (`LyricLine { startMs, text }`,
server `/lyrics` sources from Genius, no translations/meanings). Needs a new
source. Word-by-word karaoke is done (1.17cs: lines sorted by startMs, one
wrapping AttributedString Text per line).

## OPEN — 4. Offline mode end-to-end check
Owed since 1.17bv. Downloads exist; never verified end-to-end on the phone.

## DONE in 1.17cu (this zip) — do not redo
- Stale lockscreen art: `publishNowPlaying` and `loadArtwork` now REMOVE the
  artwork key when a track has no art (was: skipped the set, so the old cover
  stayed under the new title — "Devon has fakemink art").
- Per-song algorithm: a radio queue (`playSingle`) now re-seeds from EVERY
  track (`isRadioQueue` + `radioSeedId`, `reseedRadio(from:)` in `loadCurrent`
  replaces the upcoming queue with fresh radio/flow from the track that just
  started). Playlists/albums/artist radio are untouched.

## User rules (do not violate)
- THEMIS uses a HEART for like, a Follow BUTTON for artists — never a star
  inside the app. Accent is black and white.
- "If it's not working then dont conclude the code is right."
- "I never believe in impossible and limitations."
- "Don't hand draw stuff — always look for a concept or already-made tools."
- Muse writes THEMIS code directly; the user has no computer, no budget for
  paid signing/plans — free, phone-only methods only.
- Personalization uses only in-app THEMIS listening, never the YouTube
  account. Automixing must NOT be on by default.
