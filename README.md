# THEMIS Mobile

Native shell (Capacitor 8) around the THEMIS web app at
<https://162-35-186-116.sslip.io>. It renders the real, already-deployed app, so
additions and fixes to the web app appear without rebuilding. Builds ship from
GitHub Actions — no Mac is needed to produce the IPA, and no Android SDK is
needed locally.

## Getting builds

Every push to `main` uploads two artifacts under **Actions → latest run**:

| Job | Artifact | Notes |
| --- | --- | --- |
| Android APK | `themis-android-apk` → `THEMIS-1.1.apk` | Already signed with the sideload key, installs as-is |
| iOS IPA | `themis-ios-ipa` → `THEMIS-1.1-unsigned.ipa` | Must be signed with your Apple ID before installing |

Pushing a tag (`git tag v1.1.0 && git push origin v1.1.0`) also publishes both
to **Releases** for a permanent download link.

## Install on Android

1. Download `THEMIS-1.1.apk` to the phone.
2. Tap it, allow "install unknown apps" for your browser or Files app.
3. Open **THEMIS**.

Android asks for confirmation on the first install only. Later builds signed
with the same key install straight over the existing app.

## Install on iOS (sideload)

1. Download `THEMIS-1.1-unsigned.ipa` to a computer.
2. Install [Sideloadly](https://sideloadly.io) or [AltStore](https://altstore.io).
3. Connect the iPhone, drop in the `.ipa`, sign in with your Apple ID, and start.
4. On the phone: **Settings → General → VPN & Device Management** → trust your
   developer certificate, then open **THEMIS**.

A free Apple ID signature expires after 7 days; Sideloadly or AltStore refreshes
it. A paid developer account gives a year. This works because the IPA is built
unsigned with `CODE_SIGNING_ALLOWED=NO` and never touches an Apple certificate in
CI.

## Changing the target server

`capacitor.config.json` → `server.url`. Change it, commit, push; both workflows
rebuild. Keep the `allowNavigation` list in step with the new host so audio and
image requests are not blocked.

## Version bumps

- `mobile/package.json` → `version`
- `android/app/build.gradle` → `versionCode` (integer, must increase) and `versionName`
- `ios/App/App.xcodeproj/project.pbxproj` → `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`

## Signing

Android release signing comes from three repository secrets, already configured:

- `ANDROID_KEYSTORE_BASE64` — the PKCS#12 key, base64 encoded
- `ANDROID_KEYSTORE_PASSWORD`
- `ANDROID_KEY_ALIAS` (`themis`)

CI writes `android/keystore.properties` at build time; nothing signed is
committed. Keep the local copy of the key out of version control: because the
app is signed with this key, losing it means Android will refuse to update an
installed copy and the app must be uninstalled first.

## Known limitation: background audio

The audio plays inside the WebView, which iOS suspends when the app goes to the
background. Pausing, backgrounding, or receiving a call can therefore stop playback
— that is the platform, not a bug in the web app. True background and lock-screen
playback needs native audio: an AVPlayer plugin on iOS and ExoPlayer/MediaSession
on Android, with the web player driving it instead of an `<audio>` element.
`mobile/ios/App/App/Info.plist` already declares `UIBackgroundModes: audio`, so a
native player can take over later without a plist change.

## About xtool

[xtool](https://github.com/xtool-org/xtool) can build iOS apps on Linux from a
SwiftPM package, which sounds like the shortcut to compiling the IPA on the VPS.
It is not usable for this project yet:

- It needs Apple's `Xcode.xip` downloaded once (a ~10 GB Apple ID login) plus the
  Swift 6.4 Linux toolchain.
- xtool 2.0 (still beta) accepts Xcode projects, but not asset catalogs,
  storyboards, or app intents — Capacitor's iOS project uses
  `Main.storyboard` and `LaunchScreen.storyboard`.
- It still ends at an unsigned app that needs an Apple ID to sign and install,
  exactly like the CI IPA.

So the macOS GitHub runner remains the reliable path. Revisit xtool when 2.0
lands storyboard support.
