#!/usr/bin/env bash
# Bundle209 emulator proof, one config per run (GitHub Actions
# matrix runs this twice: small 720x1600@320dpi API34 +
# large 1080x2400@420dpi API35). Adapted from the proven
# ci-emulator-proof.sh instrument pattern, trimmed to 209 scope:
# widget prev/no-heart + circular stat icon, widget controls,
# lockscreen, login -> home/search/player/play/next (ProofTest
# test01), session persistence (test02). Never prints credentials.
set +e
NAME="${EMU_NAME:-emu209}"
API="${EMU_API:-35}"
W="${EMU_W:-1080}"; H="${EMU_H:-2400}"; DPI="${EMU_DPI:-420}"
OUT="${PROOF_OUT:-$PWD/proof-out-$NAME}"
mkdir -p "$OUT"
SUMMARY="$OUT/proof-summary-$NAME.txt"
: > "$SUMMARY"
log() { echo "[209 $NAME $(date +%H:%M:%S)] $*" | tee -a "$SUMMARY"; }
log "config name=$NAME api=$API size=${W}x${H} dpi=$DPI"
log "test_user_present=$([ -n "$THEMIS_TEST_USER" ] && echo yes || echo no)"

SDK="${ANDROID_SDK_ROOT:-$ANDROID_HOME}"
export ANDROID_AVD_HOME="$HOME/.android/avd"; mkdir -p "$ANDROID_AVD_HOME"
export PATH="$SDK/platform-tools:$SDK/emulator:$SDK/cmdline-tools/latest/bin:$PATH"
DEBUG_APK="android-native/app/build/outputs/apk/debug/app-debug.apk"
TEST_APK="android-native/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk"
ls -la "$DEBUG_APK" "$TEST_APK" 2>&1 | tee -a "$SUMMARY"
ls /dev/kvm 2>&1 | tee -a "$SUMMARY"

yes | sdkmanager --licenses > /dev/null 2>&1
timeout 600 sdkmanager "platform-tools" "emulator" \
  "system-images;android-$API;google_apis;x86_64" >> "$OUT/sdk.log" 2>&1
log "sdkmanager_exit=$?"
echo no | avdmanager create avd -n "$NAME" \
  -k "system-images;android-$API;google_apis;x86_64" --force >> "$OUT/sdk.log" 2>&1
log "avd_exit=$?"
AVD_CFG="$ANDROID_AVD_HOME/$NAME.avd/config.ini"
# Exact framebuffer in the AVD config (wm override caps height on
# the default framebuffer, proven in ci-emulator-proof.sh).
sed -i.bak -E "s/^hw.lcd.width=.*/hw.lcd.width=$W/; s/^hw.lcd.height=.*/hw.lcd.height=$H/; s/^hw.lcd.density=.*/hw.lcd.density=$DPI/" "$AVD_CFG"
grep -E "^hw.lcd.(width|height|density)=" "$AVD_CFG" | tee -a "$SUMMARY"

emulator -avd "$NAME" -no-window -no-audio -no-boot-anim \
  -gpu swiftshader_indirect -no-snapshot -wipe-data -memory 4096 -cores 4 \
  > "$OUT/emulator.log" 2>&1 &
EMU_PID=$!
timeout 120 adb wait-for-device
BOOTED=""
for i in $(seq 1 120); do
  if ! kill -0 $EMU_PID 2>/dev/null; then log "emulator died"; break; fi
  B=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  if [ "$B" = "1" ]; then BOOTED=1; break; fi
  sleep 5
done
log "boot=${BOOTED:-timeout} after ~$((i * 5))s"
if [ -z "$BOOTED" ]; then
  tail -n 60 "$OUT/emulator.log" | tee -a "$SUMMARY"
  kill $EMU_PID 2>/dev/null
  log "PROOF209_RESULT=FAIL emulator did not boot"
  exit 1
fi
adb shell wm size "${W}x${H}" > /dev/null
adb shell wm density "$DPI" > /dev/null
log "display=$(adb shell wm size | tr -d '\r') $(adb shell wm density | tr -d '\r')"
log "android_release=$(adb shell getprop ro.build.version.release | tr -d '\r') sdk=$(adb shell getprop ro.build.version.sdk | tr -d '\r') model=$(adb shell getprop ro.product.model | tr -d '\r')"
adb shell settings put global window_animation_scale 0
adb shell settings put global transition_animation_scale 0
adb shell settings put global animator_duration_scale 0
adb install -r "$DEBUG_APK" 2>&1 | tail -n 2 | tee -a "$SUMMARY"
adb install -r "$TEST_APK" 2>&1 | tail -n 2 | tee -a "$SUMMARY"
adb shell pm grant app.themis.player android.permission.POST_NOTIFICATIONS
adb shell pm grant app.themis.player android.permission.RECORD_AUDIO
log "installed version: $(adb shell dumpsys package app.themis.player 2>/dev/null | grep -m1 versionName | tr -d '\r') $(adb shell dumpsys package app.themis.player 2>/dev/null | grep -m1 versionCode | tr -d '\r')"
adb logcat -c

run_inst() { # label timeout class [extra -e args...]
  local label="$1" tmo="$2" cls="$3"; shift 3
  log "running $label ($cls)"
  timeout "$tmo" adb shell am instrument -w -r "$@" \
    -e class "$cls" \
    app.themis.player.test/androidx.test.runner.AndroidJUnitRunner \
    > "$OUT/instrument-$label.log" 2>&1
  log "instrument_${label}_exit=$?"
  grep -E "PROOF_|OK \(|FAILURES|INSTRUMENTATION" "$OUT/instrument-$label.log" | tee -a "$SUMMARY"
}

run_inst bundle209 300 'app.themis.player.Bundle209ProofTest'
run_inst widget 300 'app.themis.player.WidgetProofTest#widgetRenderAndControls'
run_inst icon 240 'app.themis.player.IconProofTest'
run_inst lock 240 'app.themis.player.LockscreenProofTest'

# Lockscreen screenshot with PIN (google_apis wakes to launcher
# otherwise; proven pattern in ci-emulator-proof.sh). Swipe/PIN
# coordinates scale with the config height.
adb shell locksettings set-pin 1234 >> "$SUMMARY" 2>&1
adb shell input keyevent KEYCODE_SLEEP; sleep 3
adb shell input keyevent KEYCODE_WAKEUP; sleep 3
adb exec-out screencap -p > "$OUT/lockscreen-$NAME.png"
log "lockscreen bytes=$(stat -c%s "$OUT/lockscreen-$NAME.png" 2>/dev/null)"
adb shell input swipe $((W/2)) $((H*85/100)) $((W/2)) $((H*35/100)) 300; sleep 2
adb shell input text 1234
adb shell input keyevent KEYCODE_ENTER; sleep 2
adb shell locksettings clear --old 1234 >> "$SUMMARY" 2>&1
adb shell input keyevent HOME; sleep 1

# Login test account -> home/search/player/play/next/background.
run_inst test01 900 'app.themis.player.ProofTest#test01LoginPlaySeekQueueBackground' \
  -e user "$THEMIS_TEST_USER" -e pass "$THEMIS_TEST_PASSWORD"
adb shell dumpsys notification --noredact 2>/dev/null | grep -iE "themis|2001" | head -10 | tee -a "$SUMMARY" || true
adb shell input keyevent HOME; sleep 2
adb exec-out screencap -p > "$OUT/home-after-test01-$NAME.png"
log "home_after bytes=$(stat -c%s "$OUT/home-after-test01-$NAME.png" 2>/dev/null)"

adb shell am force-stop app.themis.player; sleep 3
run_inst test02 300 'app.themis.player.ProofTest#test02SessionPersistsAfterProcessDeath'

mkdir -p "$OUT/screenshots-$NAME"
timeout 120 adb pull /sdcard/Android/data/app.themis.player/files/proof/. \
  "$OUT/screenshots-$NAME/" >> "$SUMMARY" 2>&1
log "screenshots=$(ls "$OUT/screenshots-$NAME" 2>/dev/null | tr '\n' ' ')"
timeout 60 adb logcat -d > "$OUT/logcat-full.txt" 2>&1
grep "THEMIS_PROOF" "$OUT/logcat-full.txt" > "$OUT/proof-logcat.txt" || true
log "themis_proof_log_lines=$(wc -l < "$OUT/proof-logcat.txt")"
timeout 20 adb emu kill || true
sleep 3; kill $EMU_PID 2>/dev/null

PASS=1
for marker in "PROOF_209_DONE" "PROOF_WIDGET_DONE" "PROOF_LOCK ok" \
              "PROOF_TEST01_DONE" "PROOF_TEST02_DONE"; do
  if grep -rq "$marker" "$OUT"/instrument-*.log; then
    log "marker_ok $marker"
  else
    log "marker_MISSING $marker"; PASS=0
  fi
done
if [ "$PASS" = 1 ]; then log "PROOF209_RESULT=PASS"; exit 0
else log "PROOF209_RESULT=FAIL see instrument logs"; exit 1; fi
