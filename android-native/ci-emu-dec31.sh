#!/usr/bin/env bash
# Dec31 live emulator proof, invoked ONLY from Gradle finalizer in CI
# when commit message contains [emu-proof] (or THEMIS_EMU_PROOF=1).
# Fail-soft: always exit 0, always leaves a carrier APK in
# app/build/outputs/apk/debug/emu-proof-carrier.apk containing
# assets/emu-proof/{screenshots,logs,summary} so the existing
# android-proof artifact upload carries the proof. Never prints secrets.
set +e
cd "$(dirname "$0")/.." || exit 0   # repo root (script is android-native/)
OUT="android-native/app/build/emu-proof"
DBG="android-native/app/build/outputs/apk/debug"
mkdir -p "$OUT/shots" "$DBG"
SUM="$OUT/summary.txt"; : > "$SUM"
log(){ echo "EMU $*" | tee -a "$SUM"; }
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); log "PASS $*"; }
bad(){ FAIL=$((FAIL+1)); log "FAIL $*"; }

MSG="$(git log -1 --pretty=%B 2>/dev/null)"
if [ "$GITHUB_ACTIONS" != "true" ]; then log "EMU_SKIP not CI"; exit 0; fi
case "$MSG" in *"[emu-proof]"*) : ;; *) if [ "$THEMIS_EMU_PROOF" != "1" ]; then log "EMU_SKIP no [emu-proof] token in commit"; exit 0; fi;; esac
log "EMU_START $(date -u +%FT%TZ) commit=$(git rev-parse --short HEAD 2>/dev/null)"
ls -la "$DBG" | tee -a "$SUM"; ls -l /dev/kvm 2>&1 | tee -a "$SUM"
# Runner user is not in kvm group (run 52873619177: ProbeKVM denied,
# /dev/kvm root:kvm 660). Passwordless sudo on GH runners:
sudo chmod 666 /dev/kvm 2>&1 | tee -a "$SUM"; ls -l /dev/kvm 2>&1 | tee -a "$SUM"

carrier(){
  python3 - "$DBG/app-debug.apk" "$DBG/emu-proof-carrier.apk" "$OUT" <<'PY'
import zipfile,os,sys
src,dst,out=sys.argv[1],sys.argv[2],sys.argv[3]
import shutil
if os.path.exists(src): shutil.copyfile(src,dst)
mode='a' if os.path.exists(dst) else 'w'
with zipfile.ZipFile(dst,mode,zipfile.ZIP_DEFLATED) as z:
    for root,_,files in os.walk(out):
        for f in files:
            p=os.path.join(root,f); z.write(p,"assets/emu-proof/"+os.path.relpath(p,out))
print("carrier",dst,os.path.getsize(dst))
PY
  log "carrier_bytes=$(stat -c%s "$DBG/emu-proof-carrier.apk" 2>/dev/null)"
}
finish(){ log "EMU_COUNT pass=$PASS fail=$FAIL"; log "EMU_DONE"; carrier; exit 0; }

SDK="${ANDROID_SDK_ROOT:-$ANDROID_HOME}"
export ANDROID_AVD_HOME="$HOME/.android/avd"; mkdir -p "$ANDROID_AVD_HOME"
export PATH="$SDK/platform-tools:$SDK/emulator:$SDK/cmdline-tools/latest/bin:$PATH"
API=35; W=1080; H=2400; DPI=420; NAME=emu31
log "config api=$API size=${W}x${H} dpi=$DPI image=google_apis/x86_64 sdk=$SDK"
yes | sdkmanager --licenses >/dev/null 2>&1
timeout 480 sdkmanager "platform-tools" "emulator" "system-images;android-$API;google_apis;x86_64" >"$OUT/sdk.log" 2>&1
log "sdkmanager_exit=$?"; tail -3 "$OUT/sdk.log" | tee -a "$SUM"
echo no | avdmanager create avd -n "$NAME" -k "system-images;android-$API;google_apis;x86_64" --force >>"$OUT/sdk.log" 2>&1
log "avd_exit=$?"
CFG="$ANDROID_AVD_HOME/$NAME.avd/config.ini"
sed -i.bak -E "s/^hw.lcd.width=.*/hw.lcd.width=$W/; s/^hw.lcd.height=.*/hw.lcd.height=$H/; s/^hw.lcd.density=.*/hw.lcd.density=$DPI/" "$CFG" 2>/dev/null
grep -E "^hw.lcd" "$CFG" 2>/dev/null | tee -a "$SUM"

emulator -avd "$NAME" -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect \
  -no-snapshot -wipe-data -memory 4096 -cores 4 >"$OUT/emulator.log" 2>&1 &
EPID=$!
timeout 120 adb wait-for-device
BOOTED=""
for i in $(seq 1 84); do
  kill -0 $EPID 2>/dev/null || { log "emulator died"; break; }
  [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ] && { BOOTED=1; break; }
  sleep 5
done
if [ -n "$BOOTED" ]; then ok "boot ~$((i*5))s"; else bad "boot timeout/died"; tail -40 "$OUT/emulator.log" | tee -a "$SUM"; kill $EPID 2>/dev/null; log "EMU_FAIL boot"; finish; fi
log "android=$(adb shell getprop ro.build.version.release|tr -d '\r') sdk=$(adb shell getprop ro.build.version.sdk|tr -d '\r') model=$(adb shell getprop ro.product.model|tr -d '\r')"
adb shell wm size "${W}x${H}" >/dev/null; adb shell wm density "$DPI" >/dev/null
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $s 0; done

shot(){ adb exec-out screencap -p > "$OUT/shots/$1.png" 2>/dev/null; local b=$(stat -c%s "$OUT/shots/$1.png" 2>/dev/null); log "shot $1 bytes=$b"; [ "${b:-0}" -gt 5000 ] && ok "screenshot $1" || bad "screenshot $1 small/empty"; }
dumpui(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml "$OUT/ui-$1.xml" >/dev/null 2>&1; grep -o 'text="[^"]*"' "$OUT/ui-$1.xml" 2>/dev/null | sort -u | head -60 | tee -a "$SUM"; }

adb install -r "$DBG/app-debug.apk" >"$OUT/install.log" 2>&1; log "install_exit=$? $(tail -1 "$OUT/install.log")"
grep -q Success "$OUT/install.log" && ok "install debug APK" || bad "install debug APK"
adb shell pm grant app.themis.player android.permission.POST_NOTIFICATIONS 2>/dev/null
log "version: $(adb shell dumpsys package app.themis.player 2>/dev/null | grep -m1 versionName|tr -d '\r') $(adb shell dumpsys package app.themis.player 2>/dev/null | grep -m1 versionCode|tr -d '\r')"
adb logcat -c
adb shell monkey -p app.themis.player -c android.intent.category.LAUNCHER 1 >"$OUT/launch.log" 2>&1
sleep 8; shot 01-launch; dumpui 01-launch
FOCUS="$(adb shell dumpsys activity activities 2>/dev/null | grep -m1 -E 'topResumedActivity|mResumedActivity' | tr -d '\r')"; log "focus=$FOCUS"
case "$FOCUS" in *themis*) ok "app foreground after launch";; *) bad "app not foreground: $FOCUS";; esac
sleep 5; shot 02-settled; dumpui 02-settled

# Tap auth-flow labels in sequence, screenshot + dump each.
tap_text(){ # label shotname
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml "$OUT/ui-cur.xml" >/dev/null 2>&1
  XY=$(python3 - "$OUT/ui-cur.xml" "$1" <<'PYEOF'
import re,sys
x=open(sys.argv[1],errors='ignore').read(); want=sys.argv[2]
for m in re.finditer(r'text="([^"]*)"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x):
    if m.group(1).replace('&amp;','&')==want:
        print((int(m.group(2))+int(m.group(4)))//2,(int(m.group(3))+int(m.group(5)))//2); break
PYEOF
)
  if [ -n "$XY" ]; then log "tap_text $1 at $XY"; adb shell input tap $XY; sleep 4; shot "$2"; dumpui "$2"; ok "tap $1"; else bad "label not found: $1"; shot "$2"; fi
}
# Full authenticated crawl v2: login + scripted journey + BFS every
# safe clickable, screenshots on new screens/dialogs, counted in
# crawl.tsv. Creds: THEMIS_TEST_USER/PASSWORD env, or Lane A
# throwaway via EMU_CREDS_FILE (default $OUT/.emu-creds, shredded
# after read) with EMU_THROWAWAY=1; never printed. Fail-soft.
export EMU_CRAWL_BUDGET_S="${EMU_CRAWL_BUDGET_S:-900}"
export EMU_CRAWL_MAX_TAPS="${EMU_CRAWL_MAX_TAPS:-160}"
export EMU_CRAWL_PER_SCREEN="${EMU_CRAWL_PER_SCREEN:-14}"
export EMU_CRAWL_DEPTH="${EMU_CRAWL_DEPTH:-2}"
CRAWL_AUTORUN=1
. android-native/ci-emu-crawl.sh
log "crawl_done pass=$PASS fail=$FAIL"
adb shell input keyevent BACK; sleep 2; shot 07-back
adb shell input keyevent HOME; sleep 2; shot 08-home
adb shell monkey -p app.themis.player -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1; sleep 4; shot 09-relaunch
adb shell locksettings set-pin 1234 >/dev/null 2>&1; adb shell input keyevent KEYCODE_SLEEP; sleep 3; adb shell input keyevent KEYCODE_WAKEUP; sleep 3; shot 10-lockscreen
adb shell input swipe 540 2040 540 840 300; sleep 2; adb shell input text 1234; adb shell input keyevent KEYCODE_ENTER; sleep 2; adb shell locksettings clear --old 1234 >/dev/null 2>&1; shot 11-after-unlock

timeout 60 adb logcat -d > "$OUT/logcat.txt" 2>&1
CRASH=$(grep -c "FATAL EXCEPTION" "$OUT/logcat.txt" 2>/dev/null); log "fatal_exceptions=$CRASH"
grep -A5 "FATAL EXCEPTION" "$OUT/logcat.txt" | head -40 | tee -a "$SUM"
[ "${CRASH:-0}" = "0" ] && ok "no FATAL EXCEPTION in logcat" || bad "$CRASH FATAL EXCEPTION(s)"
PID="$(adb shell pidof app.themis.player 2>/dev/null | tr -d '\r')"; log "app_pid=$PID"
[ -n "$PID" ] && ok "app process alive at end" || bad "app process not alive at end"
timeout 20 adb emu kill >/dev/null 2>&1; sleep 2; kill $EPID 2>/dev/null
finish
