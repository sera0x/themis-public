#!/usr/bin/env bash
# Emulator proof for THEMIS Android, run in Codemagic after the APK build.
# Never fails the build (APK artifacts must publish); the verdict is in
# proof-out/proof-summary.txt + instrument logs + screenshots.
set +e
OUT="${CM_BUILD_DIR:-$PWD}/proof-out"
mkdir -p "$OUT"
SUMMARY="$OUT/proof-summary.txt"
: > "$SUMMARY"
log() { echo "[proof $(date +%H:%M:%S)] $*" | tee -a "$SUMMARY"; }

if ! command -v timeout >/dev/null 2>&1; then
  timeout() { local s=$1; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }
fi
SDK="${ANDROID_SDK_ROOT:-$ANDROID_HOME}"
export ANDROID_AVD_HOME="$HOME/.android/avd"; mkdir -p "$ANDROID_AVD_HOME"
log "sdk=$SDK"
export PATH="$SDK/platform-tools:$SDK/emulator:$SDK/cmdline-tools/latest/bin:$SDK/tools/bin:$PATH"
which adb emulator sdkmanager avdmanager | tee -a "$SUMMARY"
ls /dev/kvm 2>&1 | tee -a "$SUMMARY"

DEBUG_APK="android-native/app/build/outputs/apk/debug/app-debug.apk"
TEST_APK="android-native/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk"
log "debug_apk=$(ls -la "$DEBUG_APK" 2>&1)"
log "test_apk=$(ls -la "$TEST_APK" 2>&1)"
log "test_user_present=$([ -n "$THEMIS_TEST_USER" ] && echo yes || echo no)"

# Codemagic free plan = Mac mini M2 only (linux/linux_x2 rejected by
# billing). No nested virtualization there, so: arm64 image + -no-accel
# (TCG software emulation). Slow boot, but a real emulator run.
ARCH=$(uname -m)
if [ "$ARCH" = "arm64" ] || [ "$ARCH" = "aarch64" ]; then
  ABI="x86_64"; ACCEL="-accel off"; export ANDROID_I_WANT_MY_TCG=yes
else
  ABI="x86_64"; ACCEL=""
fi
log "arch=$ARCH abi=$ABI accel=${ACCEL:-kvm}"

yes | sdkmanager --licenses > /dev/null 2>&1
# Main proof emulator: API 35 (Android 15, = targetSdk) google_apis
# image -- up from API 33 default (Excel 2026-12-21: at least a
# higher Android version). Stock Android, NOT HyperOS: shape can
# match his Xiaomi, SystemUI/lockscreen behaviour cannot.
timeout 600 sdkmanager "platform-tools" "emulator" "system-images;android-35;google_apis;$ABI" \
  >> "$OUT/sdk.log" 2>&1
log "sdkmanager35_exit=$?"

echo no | avdmanager create avd -n proof35 \
  -k "system-images;android-35;google_apis;$ABI" --force >> "$OUT/sdk.log" 2>&1
log "avd35_exit=$?"
# Xiaomi shape in the AVD hardware config itself: wm size override
# caps height at 1920 on the default 320x640 framebuffer (proven
# run 50885868679: override 1200x1920, screenshots 1200x1920).
AVD_CFG="$ANDROID_AVD_HOME/proof35.avd/config.ini"
sed -i.bak -E 's/^hw.lcd.width=.*/hw.lcd.width=1200/; s/^hw.lcd.height=.*/hw.lcd.height=2670/; s/^hw.lcd.density=.*/hw.lcd.density=460/' "$AVD_CFG"
grep -E "^hw.lcd.(width|height|density)=" "$AVD_CFG" | tee -a "$SUMMARY"

emulator -avd proof35 -no-window -no-audio -no-boot-anim \
  -gpu swiftshader_indirect -no-snapshot -wipe-data -memory 2048 -cores 4 $ACCEL \
  > "$OUT/emulator35.log" 2>&1 &
EMU_PID=$!

timeout 120 adb wait-for-device
BOOTED=""
for i in $(seq 1 120); do
  if ! kill -0 $EMU_PID 2>/dev/null; then log "emulator process died"; break; fi
  B=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  if [ "$B" = "1" ]; then BOOTED=1; break; fi
  sleep 5
done
log "boot35=${BOOTED:-timeout} after ~$((i * 5))s"
if [ -z "$BOOTED" ]; then
  tail -n 60 "$OUT/emulator35.log" | tee -a "$SUMMARY"
  kill $EMU_PID 2>/dev/null
  log "PROOF_RESULT=FAIL emulator35 did not boot"
  exit 0
fi

# Xiaomi shape: Excel's 24129PN74C is 1200x2670. Density 460.
adb shell wm size 1200x2670
adb shell wm density 460
log "display=$(adb shell wm size | tr -d '\r') $(adb shell wm density | tr -d '\r')"
log "android_release=$(adb shell getprop ro.build.version.release | tr -d '\r') sdk=$(adb shell getprop ro.build.version.sdk | tr -d '\r') model=$(adb shell getprop ro.product.model | tr -d '\r')"
adb shell settings put global window_animation_scale 0
adb shell settings put global transition_animation_scale 0
adb shell settings put global animator_duration_scale 0
adb install -r "$DEBUG_APK" 2>&1 | tail -n 2 | tee -a "$SUMMARY"
adb install -r "$TEST_APK" 2>&1 | tail -n 2 | tee -a "$SUMMARY"
adb shell pm grant app.themis.player android.permission.POST_NOTIFICATIONS
adb shell pm grant app.themis.player android.permission.RECORD_AUDIO
adb logcat -c

# --- Launcher icon proof: adaptive icon render + launcher screens ---
log "launcher icon proof"
timeout 240 adb shell am instrument -w -r \
  -e class 'app.themis.player.IconProofTest' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument-icon.log" 2>&1
log "instrument_icon_exit=$?"
grep -E "PROOF_ICON|OK \(|FAILURES|INSTRUMENTATION" "$OUT/instrument-icon.log" | tee -a "$SUMMARY"
mkdir -p "$OUT/launcher"
adb shell input keyevent HOME
sleep 3
adb exec-out screencap -p > "$OUT/launcher/launcher-home.png"
adb shell input swipe 600 2200 600 800 300
sleep 3
adb exec-out screencap -p > "$OUT/launcher/launcher-drawer.png"
log "launcher_home bytes=$(stat -c%s "$OUT/launcher/launcher-home.png" 2>/dev/null) drawer bytes=$(stat -c%s "$OUT/launcher/launcher-drawer.png" 2>/dev/null)"
adb shell input keyevent HOME
sleep 1

# --- Opening animation proof: frozen start/mid/end + reduced-motion
# frames for visual check, then the tap-skip / reduced-fade test.
# Animator scale back to 0 afterwards so the main proof is unchanged.
log "splash proof screenshots"
adb shell settings put global animator_duration_scale 1
mkdir -p "$OUT/splash"
for spec in "start 0.10" "mid 0.52" "end 0.86"; do
  set -- $spec
  adb shell am force-stop app.themis.player
  sleep 1
  adb shell am start -n app.themis.player/.MainActivity \
    --ef splash_proof_progress "$2" > /dev/null 2>&1
  sleep 4
  adb exec-out screencap -p > "$OUT/splash/splash-$1.png"
  log "splash_$1 bytes=$(stat -c%s "$OUT/splash/splash-$1.png" 2>/dev/null || stat -f%z "$OUT/splash/splash-$1.png" 2>/dev/null)"
done
adb shell am force-stop app.themis.player
sleep 1
adb shell settings put global animator_duration_scale 0
# proof_progress holds the finished static frame reduced motion shows;
# the auto-fade itself is asserted by SplashProofTest below.
adb shell am start -n app.themis.player/.MainActivity \
  --ef splash_proof_progress 1.0 --ez splash_proof_reduced true > /dev/null 2>&1
sleep 4
adb exec-out screencap -p > "$OUT/splash/splash-reduced.png"
log "splash_reduced bytes=$(stat -c%s "$OUT/splash/splash-reduced.png" 2>/dev/null || stat -f%z "$OUT/splash/splash-reduced.png" 2>/dev/null)"
adb shell am force-stop app.themis.player
sleep 1
log "running splash tap-skip / reduced-motion test"
timeout 240 adb shell am instrument -w -r \
  -e class 'app.themis.player.SplashProofTest' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument-splash.log" 2>&1
log "instrument_splash_exit=$?"
grep -E "PROOF_SPLASH|OK \(|FAILURES|INSTRUMENTATION" "$OUT/instrument-splash.log" | tee -a "$SUMMARY"

log "running tap feedback proof (0.5.10 wave/tap: shrink only, no glow/box)"
timeout 240 adb shell am instrument -w -r \
  -e class 'app.themis.player.TapFeedbackProofTest' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument-tap.log" 2>&1
log "instrument_tap_exit=$?"
grep -E "PROOF_TAP|OK \(|FAILURES|INSTRUMENTATION" "$OUT/instrument-tap.log" | tee -a "$SUMMARY"

log "running song cache proof (hit replay/seek/final, LRU, key)"
timeout 240 adb shell am instrument -w -r \
  -e class 'app.themis.player.CacheProofTest' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument-cache.log" 2>&1
log "instrument_cache_exit=$?"
grep -E "PROOF_CACHE|OK \(|FAILURES|INSTRUMENTATION" "$OUT/instrument-cache.log" | tee -a "$SUMMARY"

log "running chat proof (badge/thread/profile photos)"
timeout 600 adb shell am instrument -w -r \
  -e user "$THEMIS_TEST_USER" -e pass "$THEMIS_TEST_PASSWORD" \
  -e class 'app.themis.player.ChatProofTest' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument-chat.log" 2>&1
log "instrument_chat_exit=$?"
grep -E "PROOF_CHAT|PROOF_SHOT|OK \(|FAILURES|INSTRUMENTATION" "$OUT/instrument-chat.log" | tee -a "$SUMMARY"

# --- 0.5.14 DJ pill session gate + miniplayer bottom progress.
# Force-stop first: fresh process must show NO player DJ pill
# before DJ is opened/talked/closed. Runs before test01, which
# opens DJ early and would unlock the pill for later shots.
log "running 0.5.14 dj-pill proof (fresh process, force-stop first)"
adb shell am force-stop app.themis.player
sleep 3
timeout 600 adb shell am instrument -w -r \
  -e user "$THEMIS_TEST_USER" -e pass "$THEMIS_TEST_PASSWORD" \
  -e class 'app.themis.player.DjPill014ProofTest' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument-014.log" 2>&1
log "instrument_014_exit=$?"
grep -E "PROOF_014|OK \\(|FAILURES|INSTRUMENTATION" "$OUT/instrument-014.log" | tee -a "$SUMMARY"

# --- 0.5.15 Liked Songs newest-first + shorter search bar.
# Runs right after 014 (session already logged in); asserts raw
# /likes last == top row, search width <=70% screen, screenshots
# 015-01/015-02 taken before asserts so failure still captures.
log "running 0.5.15 liked-order proof"
timeout 600 adb shell am instrument -w -r \
  -e user "$THEMIS_TEST_USER" -e pass "$THEMIS_TEST_PASSWORD" \
  -e class 'app.themis.player.Liked015ProofTest' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument-015.log" 2>&1
log "instrument_015_exit=$?"
grep -E "PROOF_015|OK \\(|FAILURES|INSTRUMENTATION" "$OUT/instrument-015.log" | tee -a "$SUMMARY"

# --- 0.5.15 resolver tiers (VISIONOS first, TV, VR demoted,
# near-end probe). Deterministic asserts; live resolve report-only.
log "running 0.5.15 resolver proof"
timeout 300 adb shell am instrument -w -r \
  -e class 'app.themis.player.Resolver015ProofTest' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument-015-resolver.log" 2>&1
log "instrument_015_resolver_exit=$?"
grep -E "PROOF_015_RESOLVER|OK \\(|FAILURES|INSTRUMENTATION" "$OUT/instrument-015-resolver.log" | tee -a "$SUMMARY"

# --- 0.5.15 DJ pools: /dj/feed parse (exact server shape,
# speak flag) + Settings DJ talk chips persist.
log "running 0.5.15 dj-pools proof"
timeout 300 adb shell am instrument -w -r \
  -e class 'app.themis.player.DjPools015ProofTest' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument-015-djpools.log" 2>&1
log "instrument_015_djpools_exit=$?"
grep -E "PROOF_015_DJPOOLS|OK \\(|FAILURES|INSTRUMENTATION" "$OUT/instrument-015-djpools.log" | tee -a "$SUMMARY"

log "running test01 login/play/seek/queue/background"
timeout 600 adb shell am instrument -w -r \
  -e user "$THEMIS_TEST_USER" -e pass "$THEMIS_TEST_PASSWORD" \
  -e class 'app.themis.player.ProofTest#test01LoginPlaySeekQueueBackground' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument1.log" 2>&1
log "instrument1_exit=$?"
grep -E "PROOF_|OK \(|FAILURES|INSTRUMENTATION" "$OUT/instrument1.log" | tee -a "$SUMMARY"

log "force-stop (process death), then test02 session persistence"
adb shell am force-stop app.themis.player
sleep 3
timeout 240 adb shell am instrument -w -r \
  -e class 'app.themis.player.ProofTest#test02SessionPersistsAfterProcessDeath' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument2.log" 2>&1
log "instrument2_exit=$?"
grep -E "PROOF_|OK \(|FAILURES|INSTRUMENTATION" "$OUT/instrument2.log" | tee -a "$SUMMARY"

log "running test03 share deep links"
timeout 300 adb shell am instrument -w -r \
  -e class 'app.themis.player.ProofTest#test03ShareDeepLinks' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument3.log" 2>&1
log "instrument3_exit=$?"
grep -E "PROOF_|OK \(|FAILURES|INSTRUMENTATION" "$OUT/instrument3.log" | tee -a "$SUMMARY"
log "running test04 repeat cycle"
timeout 300 adb shell am instrument -w -r \
  -e class 'app.themis.player.ProofTest#test04RepeatCycle' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument4.log" 2>&1
log "instrument4_exit=$?"
grep -E "PROOF_|OK \(|FAILURES|INSTRUMENTATION" "$OUT/instrument4.log" | tee -a "$SUMMARY"
log "running test05 balanced quality"
timeout 300 adb shell am instrument -w -r \
  -e class 'app.themis.player.ProofTest#test05BalancedQuality' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument5.log" 2>&1
log "instrument5_exit=$?"
grep -E "PROOF_|OK \(|FAILURES|INSTRUMENTATION" "$OUT/instrument5.log" | tee -a "$SUMMARY"
log "running parity12 proof (16 shots)"
timeout 600 adb shell am instrument -w -r \
  -e class 'app.themis.player.ParityProofTest' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument-parity.log" 2>&1
log "instrument_parity_exit=$?"
grep -E "PROOF_PARITY|FAILURES|INSTRUMENTATION" "$OUT/instrument-parity.log" | tee -a "$SUMMARY"
log "running 0.5.8 batch proof (asserts + labelled shots)"
timeout 600 adb shell am instrument -w -r \
  -e class 'app.themis.player.Batch058ProofTest' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument-058.log" 2>&1
log "instrument_058_exit=$?"
grep -E "PROOF_058|FAILURES|INSTRUMENTATION" "$OUT/instrument-058.log" | tee -a "$SUMMARY"
# Lockscreen/media notification state after playback proof:
adb shell dumpsys notification --noredact 2>/dev/null | grep -iE "themis|2001|2101" | head -20 | tee -a "$SUMMARY" || true
log "running widget proof (render medium+small, next/toggle/prev broadcasts)"
timeout 300 adb shell am instrument -w -r \
  -e class 'app.themis.player.WidgetProofTest#widgetRenderAndControls' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument-widget.log" 2>&1
log "instrument_widget_exit=$?"
grep -E "PROOF_WIDGET|FAILURES|INSTRUMENTATION" "$OUT/instrument-widget.log" | tee -a "$SUMMARY"

# --- Lockscreen proof: FLAG_LOCK path on API 35 + locked screenshot.
# Stock Android lockscreen only -- HyperOS behaviour is phone-only.
log "running lockscreen proof (FLAG_LOCK id change)"
timeout 240 adb shell am instrument -w -r \
  -e class 'app.themis.player.LockscreenProofTest' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument-lock.log" 2>&1
log "instrument_lock_exit=$?"
grep -E "PROOF_LOCK|OK \(|FAILURES|INSTRUMENTATION" "$OUT/instrument-lock.log" | tee -a "$SUMMARY"
mkdir -p "$OUT/lockscreen"
adb shell dumpsys notification --noredact 2>/dev/null | grep -iE "themis|2001" | head -10 | tee -a "$SUMMARY" || true
# google_apis image wakes straight to launcher (no lock by
# default, proven run 50885868679 screenshot was home screen).
# Set a PIN so wake really shows the lockscreen over the FLAG_LOCK
# wallpaper, capture, then unlock and clear the PIN.
adb shell locksettings set-pin 1234 >> "$SUMMARY" 2>&1
adb shell input keyevent KEYCODE_SLEEP
sleep 3
adb shell input keyevent KEYCODE_WAKEUP
sleep 3
adb shell dumpsys window windows 2>/dev/null | grep -iE "isStatusBarKeyguard|mDreamingLockscreen" | head -3 | tee -a "$SUMMARY" || true
adb exec-out screencap -p > "$OUT/lockscreen/lockscreen-api35.png"
log "lockscreen bytes=$(stat -c%s "$OUT/lockscreen/lockscreen-api35.png" 2>/dev/null)"
adb shell input swipe 600 2300 600 900 300
sleep 2
adb shell input text 1234
adb shell input keyevent KEYCODE_ENTER
sleep 2
adb shell locksettings clear --old 1234 >> "$SUMMARY" 2>&1
adb shell input keyevent HOME
sleep 1

# --- Audio-focus proof: permanent focus loss (WhatsApp call shape)
# pauses, watchdog auto-resumes after abandon, user pause stays.
log "running audio-focus proof (permanent loss auto-resume)"
timeout 360 adb shell am instrument -w -r \
  -e class 'app.themis.player.AudioFocusProofTest' \
  app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
  > "$OUT/instrument-focus.log" 2>&1
log "instrument_focus_exit=$?"
grep -E "PROOF_FOCUS|OK \(|FAILURES|INSTRUMENTATION" "$OUT/instrument-focus.log" | tee -a "$SUMMARY"

# --- Density/insets proof: Infinix-class, default+large-font, high dpi.
# Header must clear the status bar; mini-player/art inside display.
log "density proof (360/393+font1.3/430dp widths + 320dpi)"
for spec in "w360 1080x2400 480 1.0" "w393 1080x2400 440 1.3" "w430 1290x2796 480 1.0" "d320 720x1600 320 1.0"; do
  set -- $spec
  adb shell wm size "$2" > /dev/null
  adb shell wm density "$3" > /dev/null
  adb shell settings put system font_scale "$4"
  adb shell am force-stop app.themis.player; sleep 2
  log "density $1 size=$2 dpi=$3 font=$4 $(adb shell wm density | tr -d '\r')"
  timeout 300 adb shell am instrument -w -r \
    -e label "$1" \
    -e class 'app.themis.player.DensityProofTest' \
    app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
    > "$OUT/instrument-density-$1.log" 2>&1
  log "instrument_density_$1_exit=$?"
  grep -E "PROOF_DENSITY|FAILURES|INSTRUMENTATION" "$OUT/instrument-density-$1.log" | tee -a "$SUMMARY"
done
adb shell wm size reset > /dev/null; adb shell wm density reset > /dev/null
adb shell settings put system font_scale 1.0
adb shell wm size 1200x2670 > /dev/null; adb shell wm density 460 > /dev/null

timeout 60 adb logcat -d > "$OUT/logcat-full.txt" 2>&1
grep "THEMIS_PROOF" "$OUT/logcat-full.txt" > "$OUT/proof-logcat.txt"
log "themis_proof_log_lines=$(wc -l < "$OUT/proof-logcat.txt")"
tail -n 20 "$OUT/proof-logcat.txt" | tee -a "$SUMMARY"

mkdir -p "$OUT/screenshots35"
timeout 120 adb pull /sdcard/Android/data/app.themis.player/files/proof/. "$OUT/screenshots35/" \
  >> "$SUMMARY" 2>&1
log "screenshots35=$(ls "$OUT/screenshots35" 2>/dev/null | tr '\n' ' ')"

timeout 20 adb emu kill || true
sleep 5
kill $EMU_PID 2>/dev/null
timeout 30 bash -c "wait $EMU_PID" 2>/dev/null; kill -9 $EMU_PID 2>/dev/null

# --- API 29 smoke: install + launch + screenshot (non-blocking) ---
log "api29 smoke start"
timeout 600 sdkmanager "system-images;android-29;default;$ABI" >> "$OUT/sdk.log" 2>&1
echo no | avdmanager create avd -n proof29 \
  -k "system-images;android-29;default;$ABI" --force >> "$OUT/sdk.log" 2>&1
emulator -avd proof29 -no-window -no-audio -no-boot-anim \
  -gpu swiftshader_indirect -no-snapshot -wipe-data -memory 2048 $ACCEL \
  > "$OUT/emulator29.log" 2>&1 &
EMU_PID=$!
timeout 120 adb wait-for-device
BOOTED=""
for i in $(seq 1 96); do
  if ! kill -0 $EMU_PID 2>/dev/null; then log "emulator29 process died"; break; fi
  B=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  if [ "$B" = "1" ]; then BOOTED=1; break; fi
  sleep 5
done
log "boot29=${BOOTED:-timeout}"
if [ -n "$BOOTED" ]; then
  adb install -r "$DEBUG_APK" 2>&1 | tail -n 2 | tee -a "$SUMMARY"
  adb shell am start -n app.themis.player/.MainActivity
  sleep 10
  mkdir -p "$OUT/screenshots29"
  adb exec-out screencap -p > "$OUT/screenshots29/api29-launch.png"
  log "api29_screenshot_bytes=$(stat -c%s "$OUT/screenshots29/api29-launch.png" 2>/dev/null)"
fi
timeout 20 adb emu kill || true
sleep 5
kill $EMU_PID 2>/dev/null

if grep -q "PROOF_CACHE hit_replay_seek_final ok" "$OUT/instrument-cache.log" && \
   grep -q "PROOF_CACHE lru ok" "$OUT/instrument-cache.log" && \
   grep -q "PROOF_CHAT_DONE" "$OUT/instrument-chat.log" && \
   grep -q "PROOF_014_DONE" "$OUT/instrument-014.log" && \
   grep -q "OK (1 test)" "$OUT/instrument-015.log" && \
   grep -q "PROOF_015_RESOLVER_DONE" "$OUT/instrument-015-resolver.log" && \
   grep -q "PROOF_015_DJPOOLS_DONE" "$OUT/instrument-015-djpools.log" && \
   grep -q "PROOF_TEST01_DONE" "$OUT/instrument1.log" && \
   grep -q "PROOF_TEST02_DONE" "$OUT/instrument2.log" && \
   grep -q "PROOF_DEEPLINK_DONE" "$OUT/instrument3.log" && \
   grep -q "PROOF_REPEAT_DONE" "$OUT/instrument4.log" && \
   grep -q "PROOF_WIDGET_DONE" "$OUT/instrument-widget.log" && \
   grep -q "PROOF_DENSITY_DONE label=w360" "$OUT/instrument-density-w360.log" && \
   grep -q "PROOF_DENSITY_DONE label=w430" "$OUT/instrument-density-w430.log"; then
  log "PROOF_RESULT=PASS"
  exit 0
else
  log "PROOF_RESULT=FAIL see instrument logs"
  exit 1
fi
