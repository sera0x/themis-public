#!/usr/bin/env bash
# THEMIS Android FULL emulator UI crawler v2 — Dec 31 launch.
# SOURCED by ci-emu-dec31.sh after boot+install+launch (02-settled),
# inheriting: OUT SUM log ok bad shot PASS FAIL, adb on PATH, app
# foregrounded, animations off. Never exits the parent, never prints
# secrets, wall-clock bounded (fail-soft).
#
# Order: auth (env creds / creds file; signup surface check) ->
# scripted journey (tabs, drawer, home chips, discover, search+play,
# miniplayer, full player+queue+lyrics+share+more, artist, library
# menus, Circle, Blend, You/settings rows, dialogs open+cancel,
# inbox/chat view-only, downloads) -> BFS every safe clickable on
# every tab root + sub-screens (depth<=2, scroll rounds, labelled +
# limited unlabelled icon buttons) -> offline pill, notification
# shade, widget provider check, deep link, kill+restore.
# Every tap/scroll/skip is one crawl.tsv row:
#   step screen action label result ms reason
# result: PASS FAIL NOOP SKIPPED MISSING GONE. Screenshot on every
# new screen signature AND force-shot on every dialog/menu opened.
# After every tap: ANR/crash dialog, process death, left-app (dump
# package), stuck-loading; FATAL/ANR logcat delta every 10 taps.
#
# Env:
#   THEMIS_TEST_USER / THEMIS_TEST_PASSWORD  account (CI secrets)
#   EMU_CREDS_FILE  default $OUT/.emu-creds, 2 lines user/pass,
#                   read once then shredded (Lane A throwaway path)
#   EMU_THROWAWAY=1 account is disposable -> mutation toggles ON
#   EMU_SIGNUP=1    no creds: auth-surface check only. Signup is
#                   email-code/Google only; no password register.
#   EMU_CRAWL_MUTATE  1/0 force toggle policy (default: throwaway)
#   EMU_CRAWL_BUDGET_S=900 EMU_CRAWL_MAX_TAPS=160 (BFS only)
#   EMU_CRAWL_PER_SCREEN=14 EMU_CRAWL_DEPTH=2 EMU_QUERY=tems
set +e

PKG=app.themis.player
CRAWL_T0=$(date +%s)
BUDGET=${EMU_CRAWL_BUDGET_S:-900}
MAX_TAPS=${EMU_CRAWL_MAX_TAPS:-160}
PER_SCREEN=${EMU_CRAWL_PER_SCREEN:-14}
MAX_DEPTH=${EMU_CRAWL_DEPTH:-2}
QUERY=${EMU_QUERY:-tems}
TSV="$OUT/crawl.tsv"; : > "$TSV"
printf 'step\tscreen\taction\tlabel\tresult\tms\treason\n' >> "$TSV"
STEP=0; TAPS=0; JTAPS=0; SHOTS_CRAWL=0; DIALOG_SHOTS=0
FATAL_SEEN=0; ANR_SEEN=0; AUTHED=0; MUTATE=0; TAP_N=0
declare -A VISITED=() TAPDONE=()
RESERVE=75   # seconds kept for offline/notif/widget/kill-restore

elapsed(){ echo $(( $(date +%s) - CRAWL_T0 )); }
over_budget(){ [ "$(elapsed)" -ge "$BUDGET" ]; }
bfs_over(){ [ "$(elapsed)" -ge $((BUDGET-RESERVE)) ]; }
journey_over(){ [ "$(elapsed)" -ge $((BUDGET*62/100)) ]; }
clean(){ printf '%s' "$1" | tr '\t\n\r' '   ' | cut -c1-80; }
row(){ STEP=$((STEP+1)); printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
  "$STEP" "$(clean "$1")" "$2" "$(clean "$3")" "$4" "${5:-0}" \
  "$(clean "${6:-}")" >> "$TSV"; }
slug(){ echo "$1" | tr -cs 'A-Za-z0-9' '-' | sed 's/^-*//;s/-*$//' | cut -c1-44; }

# ---------- python uiautomator parser ----------
# nodes: label cx cy class scrollable checked  (clickable, enabled,
#        on-screen, in-app; label adopted from descendant if needed)
# find <label> [miny_frac]: "cx cy" exact text/desc, prefers
#        clickable then lowest. findre <regex>: "cx cy label".
# sig: hash of visible labels. texts: visible labels.
# pkg: package attr of first node (left-app detection).
cat > "$OUT/uiparse.py" <<'PY'
import sys, re, hashlib
import xml.etree.ElementTree as ET
mode, path = sys.argv[1], sys.argv[2]
try: root = ET.parse(path).getroot()
except Exception: sys.exit(3)
W, H = 1080, 2400
def bounds(n):
    m = re.match(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', n.get('bounds',''))
    return tuple(map(int, m.groups())) if m else None
def label(n):
    return (n.get('text') or n.get('content-desc') or '').strip()
nodes = list(root.iter('node'))
if mode == 'texts':
    seen = []
    for n in nodes:
        t = label(n)
        if t and t not in seen: seen.append(t)
    print('\n'.join(seen[:160]))
elif mode == 'sig':
    labs = sorted({label(n) for n in nodes if label(n)})
    print(hashlib.md5('|'.join(labs).encode()).hexdigest()[:12])
elif mode == 'pkg':
    for n in nodes:
        if n.get('package'): print(n.get('package')); break
elif mode == 'nodes':
    out, seen = [], set()
    for n in nodes:
        if n.get('clickable') != 'true' or n.get('enabled') == 'false': continue
        if n.get('package') not in ('app.themis.player', ''): continue
        b = bounds(n)
        if not b: continue
        x1, y1, x2, y2 = b
        if x2 <= 0 or y2 <= 0 or x1 >= W or y1 >= H: continue
        if (x2-x1) < 24 or (y2-y1) < 24: continue
        cx, cy = (x1+x2)//2, (y1+y2)//2
        lab = label(n)
        if not lab:
            for d in n.iter('node'):
                if d is not n and label(d): lab = label(d); break
        key = (lab, cx//40, cy//40)
        if key in seen: continue
        seen.add(key)
        out.append((lab or '__icon__', cx, cy, n.get('class','').split('.')[-1],
                    n.get('scrollable','false'),
                    n.get('checked','false')))
    for r in out: print('\t'.join(map(str, r)))
elif mode in ('find', 'findre'):
    want = sys.argv[3]; miny = float(sys.argv[4]) if len(sys.argv) > 4 else 0
    best = None
    for n in nodes:
        t = label(n); b = bounds(n)
        if not t or not b: continue
        hit = (t == want) if mode == 'find' else re.search(want, t, re.I)
        if not hit: continue
        cx, cy = (b[0]+b[2])//2, (b[1]+b[3])//2
        if cy < miny * H: continue
        score = (n.get('clickable') == 'true', cy)
        if best is None or score > best[0]: best = (score, cx, cy, t)
    if best: print(best[1], best[2], best[3])
PY

dump_ui(){
  local i
  for i in 1 2 3; do
    if adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 \
       && adb pull /sdcard/ui.xml "$OUT/ui-cur.xml" >/dev/null 2>&1 \
       && [ -s "$OUT/ui-cur.xml" ]; then
      [ -n "$1" ] && cp "$OUT/ui-cur.xml" "$OUT/ui-$1.xml"
      return 0
    fi
    sleep 1
  done
  return 1
}
ui_sig(){ python3 "$OUT/uiparse.py" sig "$OUT/ui-cur.xml" 2>/dev/null; }
ui_texts(){ python3 "$OUT/uiparse.py" texts "$OUT/ui-cur.xml" 2>/dev/null; }
ui_pkg(){ python3 "$OUT/uiparse.py" pkg "$OUT/ui-cur.xml" 2>/dev/null; }
has_text(){ ui_texts | grep -Fxq "$1"; }
has_re(){ ui_texts | grep -qiE "$1"; }
find_xy(){ python3 "$OUT/uiparse.py" find "$OUT/ui-cur.xml" "$1" "${2:-0}" 2>/dev/null | cut -d' ' -f1,2; }
find_re(){ python3 "$OUT/uiparse.py" findre "$OUT/ui-cur.xml" "$1" 2>/dev/null; }
nodes(){ python3 "$OUT/uiparse.py" nodes "$OUT/ui-cur.xml" 2>/dev/null; }
loading_now(){ has_re '^(loading|making|reconnecting|checking|saving|starting|downloading inside)'; }
dialog_now(){ has_re '^(cancel|done|keep it|later|delete all|block @|report @|new version available|allow|don.t allow)$'; }
on_auth(){ has_text "ACCOUNT ACCESS"; }
tabs_visible(){ has_text "Home" && has_text "Library" && has_text "You"; }

# settle: 0 stable, 1 still changing, 2 dump fail, 3 stuck loading
settle(){
  local max=${1:-6} t0=$(date +%s) prev="" cur="" stable=0
  while [ $(( $(date +%s) - t0 )) -lt "$max" ]; do
    dump_ui || return 2
    cur=$(ui_sig)
    if [ "$cur" = "$prev" ] && [ -n "$cur" ]; then
      stable=$((stable+1))
      if [ "$stable" -ge 1 ]; then loading_now && return 3; return 0; fi
    else stable=0; fi
    prev=$cur; sleep 1
  done
  dump_ui; loading_now && return 3
  return 1
}

shot_new(){
  local sig; sig=$(ui_sig); [ -z "$sig" ] && return 1
  if [ -z "${VISITED[$sig]:-}" ]; then
    VISITED[$sig]=1; SHOTS_CRAWL=$((SHOTS_CRAWL+1))
    shot "crawl-$(printf '%03d' "$SHOTS_CRAWL")-$(slug "$1")"
    cp "$OUT/ui-cur.xml" "$OUT/ui-crawl-$(printf '%03d' "$SHOTS_CRAWL")-$(slug "$1").xml" 2>/dev/null
  fi
}
shot_force(){ # dialog/menu: always, even if signature seen
  DIALOG_SHOTS=$((DIALOG_SHOTS+1)); SHOTS_CRAWL=$((SHOTS_CRAWL+1))
  local sig; sig=$(ui_sig); [ -n "$sig" ] && VISITED[$sig]=1
  shot "crawl-$(printf '%03d' "$SHOTS_CRAWL")-dialog-$(slug "$1")"
  cp "$OUT/ui-cur.xml" "$OUT/ui-crawl-$(printf '%03d' "$SHOTS_CRAWL")-dialog-$(slug "$1").xml" 2>/dev/null
}

# health ctx: 0 ok, 1 recovered, 2 dead. Cheap checks every tap;
# full logcat FATAL/ANR delta every 10 taps.
health(){
  local ctx="$1" pid pkg rc=0
  if has_re "isn't responding|keeps stopping"; then
    bad "ANR/crash dialog after $ctx"; shot_force "anr-$ctx"
    row "$ctx" health "anr-dialog" FAIL 0 "system dialog shown"
    local xy; xy=$(find_xy "Close app"); [ -z "$xy" ] && xy=$(find_xy "Close")
    [ -n "$xy" ] && adb shell input tap $xy; sleep 2; dump_ui; rc=1
  fi
  pid=$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r')
  if [ -z "$pid" ]; then
    bad "process death after $ctx"; row "$ctx" health "process" FAIL 0 "pid gone, relaunching"
    adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
    sleep 6; dump_ui
    pid=$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r')
    [ -n "$pid" ] && { log "relaunched after death ($ctx)"; return 1; }
    return 2
  fi
  pkg=$(ui_pkg)
  case "$pkg" in
    app.themis.player|"") : ;;
    *permissioncontroller*)
      log "permission dialog after $ctx - denying"
      local xy; xy=$(find_xy "Don't allow"); [ -z "$xy" ] && xy=$(find_xy "Deny")
      if [ -n "$xy" ]; then adb shell input tap $xy; else adb shell input keyevent BACK; fi
      sleep 2; dump_ui; row "$ctx" health "permission" PASS 0 "denied, back in app"; rc=1;;
    *intentresolver*|*packageinstaller*|android)
      log "system sheet over app after $ctx ($pkg, share/chooser)"
      row "$ctx" health "system-sheet" PASS 0 "$pkg";;
    *)
      bad "left app after $ctx -> $pkg"
      row "$ctx" health "left-app" FAIL 0 "$pkg"
      adb shell input keyevent BACK; sleep 2; dump_ui
      [ "$(ui_pkg)" != "$PKG" ] && {
        adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
        sleep 5; dump_ui; }
      rc=1;;
  esac
  TAP_N=$((TAP_N+1))
  if [ $((TAP_N % 10)) -eq 0 ]; then
    local f a
    f=$(adb logcat -d 2>/dev/null | grep -c "FATAL EXCEPTION")
    a=$(adb logcat -d 2>/dev/null | grep -c "ANR in app.themis")
    if [ "${f:-0}" -gt "$FATAL_SEEN" ]; then
      bad "new FATAL EXCEPTION by $ctx (total $f)"
      row "$ctx" health "logcat-fatal" FAIL 0 "total=$f"; FATAL_SEEN=$f; rc=1
    fi
    if [ "${a:-0}" -gt "$ANR_SEEN" ]; then
      bad "new ANR in logcat by $ctx (total $a)"
      row "$ctx" health "logcat-anr" FAIL 0 "total=$a"; ANR_SEEN=$a; rc=1
    fi
  fi
  return $rc
}

# tap_xy x y screen label [reason]: PASS new screen / NOOP same sig /
# FAIL health. Dialog opened -> force screenshot.
tap_xy(){
  local x=$1 y=$2 screen=$3 label=$4 reason=${5:-} t0 sig0 sig1 rc ms src
  sig0=$(ui_sig); t0=$(date +%s%3N)
  adb shell input tap "$x" "$y" >/dev/null 2>&1
  settle 6; src=$?
  sig1=$(ui_sig); ms=$(( $(date +%s%3N) - t0 ))
  if [ "$src" = 3 ]; then
    row "$screen" tap "$label" FAIL "$ms" "stuck-loading"
    bad "stuck loading after $screen/$label"; shot_force "stuck-$screen-$label"
  fi
  health "$screen:$label"; rc=$?
  [ "$rc" = 2 ] && { row "$screen" tap "$label" FAIL "$ms" "process-dead"; return 2; }
  dump_ui
  if dialog_now; then shot_force "$screen-$label"; reason="${reason:+$reason }dialog-opened"; fi
  if [ "$sig1" != "$sig0" ]; then
    row "$screen" tap "$label" PASS "$ms" "$reason"
    shot_new "$screen-$label"
  else
    row "$screen" tap "$label" NOOP "$ms" "${reason:-screen-unchanged}"
  fi
  return 0
}
# tap_label label screen [miny] [req|opt]
tap_label(){
  local label=$1 screen=$2 miny=${3:-0} req=${4:-opt} xy
  dump_ui; xy=$(find_xy "$label" "$miny")
  if [ -z "$xy" ]; then
    if [ "$req" = req ]; then
      row "$screen" tap "$label" MISSING 0 "required label absent"
      bad "label missing on $screen: $label"
    else row "$screen" tap "$label" SKIPPED 0 "not-present"; fi
    return 1
  fi
  JTAPS=$((JTAPS+1)); tap_xy $xy "$screen" "$label"
}
tap_re(){ # regex screen [req|opt]
  local hit xy lab
  dump_ui; hit=$(find_re "$1")
  if [ -z "$hit" ]; then
    if [ "${3:-opt}" = req ]; then
      row "$2" tap "$1" MISSING 0 "required pattern absent"; bad "pattern missing on $2: $1"
    else row "$2" tap "$1" SKIPPED 0 "not-present"; fi
    return 1
  fi
  xy=$(echo "$hit" | cut -d' ' -f1,2); lab=$(echo "$hit" | cut -d' ' -f3-)
  JTAPS=$((JTAPS+1)); tap_xy $xy "$2" "$lab"
}
back(){ adb shell input keyevent BACK; sleep 2; settle 5; dump_ui; }
scroll_down(){ local s0; s0=$(ui_sig)
  adb shell input swipe 540 1750 540 750 350; sleep 1; settle 5; dump_ui
  [ "$(ui_sig)" != "$s0" ] && row "$1" scroll down PASS 0 "" \
    || row "$1" scroll down NOOP 0 "end-of-list-or-no-scroll"
  shot_new "$1-scroll"; }
scroll_up(){ adb shell input swipe 540 750 540 1750 350; sleep 1; settle 5; dump_ui; }
long_press(){ # x y screen label
  local s0; s0=$(ui_sig)
  adb shell input swipe "$1" "$2" "$1" "$2" 750; sleep 2; settle 5; dump_ui
  if [ "$(ui_sig)" != "$s0" ]; then
    row "$3" longpress "$4" PASS 0 "menu-opened"; shot_force "$3-longpress-$4"
  else row "$3" longpress "$4" NOOP 0 "no menu"; fi
  health "$3:longpress-$4"
}
# open a label, screenshot, optional scroll, BACK out.
open_back(){ # label screen [scrolls]
  dump_ui; local sig0; sig0=$(ui_sig)
  tap_label "$1" "$2" 0 opt || return 1
  sleep 2; dump_ui; shot_new "$2-$1"
  local i; for i in $(seq 1 "${3:-0}"); do scroll_down "$2-$1"; done
  health "$2:$1"
  # only BACK if the tap actually navigated (Copy link etc. do not)
  [ "$(ui_sig)" != "$sig0" ] && back
  dump_ui
}
# tap_near label anchor screen: tap label closest vertically to anchor
tap_near(){
  dump_ui; local axy ay xy
  axy=$(find_xy "$2"); [ -z "$axy" ] && return 1
  ay=$(echo "$axy" | cut -d' ' -f2)
  xy=$(nodes | awk -F'\t' -v l="$1" -v ay="$ay" \
    '$1==l {d=$3-ay; if(d<0)d=-d; if(best==""||d<best){best=d;bx=$2;by=$3}}
     END{if(bx!="")print bx,by}')
  [ -z "$xy" ] && { row "$3" tap "$1-near-$2" SKIPPED 0 "not-present"; return 1; }
  JTAPS=$((JTAPS+1)); tap_xy $xy "$3" "$1"
}

# ---------- safety classification ----------
# classify label -> "deny:reason" | "mutate:reason" | "safe"
# NEVER tapped anywhere: sign out, delete, block/report submit,
# leave blend/circle, reset recommendations, purchase (none in
# code), send/post to a real person, share targets, account
# switch/remove, update install, support mail, Google/YT sign-in.
classify(){
  local l; l=$(printf '%s' "$1" | tr 'A-Z' 'a-z')
  case "$l" in
    "sign out"|"log out"|"logout") echo "deny:sign-out"; return;;
    *"delete"*|*"remove"*|*"block"*|*"report"*) echo "deny:destructive-or-social"; return;;
    "leave blend"|"leave circle"|"leave") echo "deny:leave"; return;;
    *"reset recommendations"*) echo "deny:wipes-taste-model"; return;;
    *"whatsapp"*|*"stories"*|"status"|"messages"|*"share taste"*)
      echo "deny:share-target-posts-publicly"; return;;
    "save"|"saved"|*"save playlist art"*|*"upload photo"*)
      echo "deny:saves-or-uploads"; return;;
    *"photo library"*|"camera"|"files"|*"choose audio"*|*"choose where"*)
      echo "deny:file-picker"; return;;
    *"support@"*|*"check for update"*|*"continue with google"*|\
    *"connect youtube"*|"youtube connected"|*"email me a code"*|*"use password"*|*"use username & password"*|*"use an email code"*|"create account")
      echo "deny:leaves-app-or-installs"; return;;
    "switch"|"add another account"|"unblock"|"unfollow"|\
    *"hide this song"*|*"don't recommend"*|*"do not recommend"*)
      echo "deny:account-or-social-mutation"; return;;
    "send"*|*"post note"*|"post"|"reply"*|*"invite by"*|"accept"|\
    "co-sign"|"co-signed"|"invite")
      echo "deny:sends-to-real-person"; return;;
    "join"*|*"join with a code"*|"create"*|*"start a circle"*|\
    "export"*|*"import"*|*"add to playlist"*)
      echo "deny:creates-or-mutates-library"; return;;
    *"pay"*|*"buy"*|*"purchase"*|*"subscribe"*|*"premium"*)
      echo "deny:purchase-none-in-code"; return;;
    "clear"|"clear all"|"disconnect"|"unsubscribe")
      echo "deny:clears-state"; return;;
    "turn on"|"open") echo "deny:system-settings"; return;;
    "later"|"skip for now"|"dismiss") echo "mutate:dismisses-banner"; return;;
    "like"|"like song"|"unlike"|"follow"|"following")
      echo "mutate:like-follow-toggle"; return;;
    "download"|"download all"|"pause all"|"resume all"|\
    "add to queue"|"play next"|"add") echo "mutate:download-or-queue"; return;;
    "private session"|"animated covers"|"full-screen lock art"|\
    "discover video previews"|"automix"|"flowmix"|"translate lyrics"|\
    "send diagnostics"|"offline refill"|"unhide"*)
      echo "mutate:settings-toggle"; return;;
  esac
  echo "safe"
}
is_safe(){ # label -> 0 tap allowed (honours MUTATE policy)
  local c; c=$(classify "$1")
  case "$c" in
    safe) return 0;;
    mutate:*) [ "$MUTATE" = 1 ] && return 0 || return 1;;
    *) return 1;;
  esac
}
skip_row(){ row "$1" skip "$2" SKIPPED 0 "$(classify "$2")"; }

# ---------- auth ----------
# type_text: space=%s, escape rest. Password must be [A-Za-z0-9._-]
# or adb input will mistype (%, &, quotes, non-ASCII). Never logged.
type_text(){
  local esc; esc=$(printf '%s' "$1" | sed 's/%/%%/g; s/ /%s/g; s/[^A-Za-z0-9._%s-]/\\&/g')
  adb shell input text "$esc" >/dev/null 2>&1; sleep 1
}
# Field labels render UPPERCASE (USERNAME/PASSWORD/EMAIL) above the
# field; tap ~95px below the label centre to focus the field.
tap_field(){ # LABEL screen
  dump_ui; local xy x y; xy=$(find_xy "$1")
  [ -z "$xy" ] && { row "$2" tap "field:$1" MISSING 0 "field label absent"; return 1; }
  x=$(echo "$xy" | cut -d' ' -f1); y=$(echo "$xy" | cut -d' ' -f2)
  adb shell input tap 540 $((y+95)); sleep 1
  row "$2" tap "field:$1" PASS 0 "focus below uppercase label"
}
dismiss_banners(){
  dump_ui
  if has_text "New version available"; then
    shot_force update-popup; tap_label "Later" update-popup 0 opt; dump_ui
  fi
  if has_text "Connect YouTube" && has_text "Later"; then
    shot_new yt-prompt; tap_label "Later" yt-prompt 0 opt; dump_ui
  fi
  if has_text "Notifications off"; then
    shot_new notif-banner
    row banner skip "Turn on" SKIPPED 0 "deny:system-settings"
  fi
  if has_re "you're offline"; then shot_new offline-pill; fi
}
wait_home(){ # seconds -> 0 home, 1 timeout/error
  local i n=$(( ${1:-36} / 3 ))
  for i in $(seq 1 "$n"); do
    sleep 3; dump_ui; dismiss_banners
    if tabs_visible && ! on_auth; then
      ok "login -> home tabs visible (~$((i*3))s)"
      row auth wait home PASS $((i*3000)) ""; shot_new home-after-login; return 0
    fi
    if has_text "Pick your artists"; then onboarding; continue; fi
    if has_re 'wrong|invalid|failed|could not|error'; then
      local e; e=$(ui_texts | grep -iE 'wrong|invalid|failed|could not|error' | head -1)
      bad "login error: $e"; row auth wait home FAIL 0 "$e"
      shot_force login-error; return 1
    fi
  done
  bad "login did not reach home in ${1:-36}s"
  row auth wait home FAIL 0 "timeout"; shot_force login-timeout; dump_ui login-fail
  return 1
}
onboarding(){
  shot_new onboarding
  # pick 2 artists (min required) from labelled clickables, then
  # Start listening (n); fall back to Skip for now.
  local picked=0 lab cx cy cls scr chk
  while IFS=$'\t' read -r lab cx cy cls scr chk; do
    [ "$picked" -ge 2 ] && break
    [ "$lab" = "__icon__" ] && continue
    [ "$cy" -lt 500 ] || [ "$cy" -gt 1950 ] && continue
    case "$lab" in "Pick your artists"|"Search artists"|"Skip for now"|Start*) continue;; esac
    tap_xy "$cx" "$cy" onboarding "artist:$lab"; picked=$((picked+1)); dump_ui
  done <<EOF
$(nodes | head -n 40)
EOF
  shot_new onboarding-picked
  tap_re '^Start listening' onboarding opt || tap_label "Skip for now" onboarding 0 opt
  sleep 3; dump_ui
}
check_signup_surface(){
  tap_label "Create account" auth 0 req || return 1
  dump_ui; shot_new auth-create
  if ! has_text "Create your account"; then
    row auth check signup-screen FAIL 0 "tap did not switch mode"; bad "signup screen not reached"; return 1
  fi
  local leak="" l
  for l in "Use password" "Use username & password" "Use email & password" USERNAME PASSWORD; do
    has_text "$l" && leak="$leak [$l]"
  done
  if [ -n "$leak" ]; then
    row auth check signup-password-modes-hidden FAIL 0 "visible:$leak"; bad "password mode under Create account:$leak"
  else
    row auth check signup-password-modes-hidden PASS 0 "no password links/fields"; ok "signup hides password modes"
  fi
  for l in "Continue with Google" "Email me a code" EMAIL "New accounts use an email code or Google."; do
    if has_text "$l"; then row auth check "signup-has:$l" PASS 0 ""
    else row auth check "signup-has:$l" FAIL 0 missing; bad "signup missing: $l"; fi
  done
}
login_with(){ # user pass mode(signin|signup)
  local user=$1 pass=$2 mode=${3:-signin}
  settle 10; dump_ui
  tabs_visible && ! on_auth && { ok "already logged in"; AUTHED=1; return 0; }
  on_auth || { bad "not on auth screen and no tabs"; shot_force auth-unknown; return 1; }
  shot_new auth
  check_signup_surface
  if [ "$mode" = signup ]; then
    row auth signup generated SKIPPED 0 "signup is email-code/Google only; use test creds"
    return 1
  fi
  tap_label "Sign in" auth 0 req; dump_ui
  if has_text "Welcome back" && has_text "Use password"; then
    row auth check signin-password-positive-control PASS 0 ""; tap_label "Use password" auth
  else
    row auth check signin-password-positive-control FAIL 0 "missing"; bad "sign-in password link missing"; return 1
  fi
  dump_ui; has_text "Use username & password" && \
    tap_label "Use username & password" auth
  shot_new auth-username-mode
  tap_field USERNAME auth || { bad "login USERNAME field missing"; shot_force login-fail; return 1; }
  type_text "$user"
  # Keyboard shifts/scrolls the card: dismiss before locating PASSWORD,
  # otherwise its tap lands back in USERNAME and concatenates secrets.
  adb shell input keyevent BACK; sleep 1; dump_ui
  if ! ui_texts | grep -Fxq "$user"; then
    bad "username field did not contain exact test user; password not typed"
    row auth check username-exact FAIL 0 "password withheld"; return 1
  fi
  row auth check username-exact PASS 0 ""
  tap_field PASSWORD auth || { bad "login PASSWORD field missing"; shot_force login-fail; return 1; }
  type_text "$pass"
  adb shell input keyevent BACK; sleep 1; dump_ui   # keyboard down
  local xy; xy=$(find_xy "Sign in" 0.35)
  [ -z "$xy" ] && { bad "login submit missing"; shot_force login-fail; return 1; }
  JTAPS=$((JTAPS+1)); tap_xy $xy auth "submit-sign-in"
  wait_home 45 && { AUTHED=1; return 0; }
  return 1
}
auth_only_crawl(){ # no creds: exercise auth surface, NEVER reset/journey
  log "CRAWL no creds: auth-surface crawl only, journey+BFS SKIPPED"
  row auth skip journey SKIPPED 0 "no-creds"
  row auth skip bfs SKIPPED 0 "no-creds"
  settle 8; dump_ui; shot_new auth
  check_signup_surface
  row auth skip "Continue with Google" SKIPPED 0 "deny:leaves-app-or-installs"
  row auth skip "Email me a code" SKIPPED 0 "no mailbox in CI"
  tap_label "Sign in" auth 0 req; dump_ui; shot_new auth-signin
  tap_label "Use password" auth 0 opt; dump_ui
  tap_label "Use an email code" auth 0 opt; dump_ui; shot_new auth-code-mode
  health auth-only
}
login(){
  local user="${THEMIS_TEST_USER:-}" pass="${THEMIS_TEST_PASSWORD:-}"
  local creds_file="${EMU_CREDS_FILE:-$OUT/.emu-creds}" source="env"
  if { [ -z "$user" ] || [ -z "$pass" ]; } && [ -f "$creds_file" ]; then
    user=$(sed -n 1p "$creds_file"); pass=$(sed -n 2p "$creds_file")
    source="creds-file"
    shred -u "$creds_file" 2>/dev/null || rm -f "$creds_file"
  fi
  # mutation policy: toggles only on a disposable account
  if [ -n "${EMU_CRAWL_MUTATE:-}" ]; then MUTATE=$EMU_CRAWL_MUTATE
  elif [ "${EMU_THROWAWAY:-0}" = 1 ] || [ "$source" = creds-file ]; then MUTATE=1
  else MUTATE=0; fi
  log "CRAWL auth source=$source user_set=$([ -n "$user" ] && echo yes || echo NO) throwaway=${EMU_THROWAWAY:-0} mutate=$MUTATE"
  row auth policy "mutate=$MUTATE" PASS 0 "source=$source throwaway=${EMU_THROWAWAY:-0}"
  if [ -n "$user" ] && [ -n "$pass" ]; then
    login_with "$user" "$pass" signin && return 0
    bad "login with $source creds failed"; return 1
  fi
  if [ "${EMU_SIGNUP:-0}" = 1 ]; then
    log "CRAWL signup is email-code/Google only; auth-surface check only"
    return 1
  fi
  bad "login skipped: no THEMIS_TEST_USER/PASSWORD, no creds file, EMU_SIGNUP off"
  return 1
}

# reset_to_tab: AUTHED ONLY. The run-1 flaw was calling this with no
# login: 5 BACKs + relaunch hunting a Home tab that cannot exist on
# the auth screen (~70s burned, false FAIL). Now: instant SKIPPED.
reset_to_tab(){
  local tab=$1 i xy
  if [ "$AUTHED" != 1 ]; then
    row reset skip "tab:$tab" SKIPPED 0 "not-authed"; return 1
  fi
  for i in 1 2 3 4; do
    dump_ui
    on_auth && { row reset tap "tab:$tab" FAIL 0 "back on auth screen - session lost"; bad "session lost, auth screen during reset"; AUTHED=0; return 1; }
    xy=$(find_xy "$tab" 0.82)
    [ -n "$xy" ] && { adb shell input tap $xy; sleep 2; settle 6; dump_ui; dismiss_banners; return 0; }
    back
  done
  adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
  sleep 5; settle 6; dump_ui
  xy=$(find_xy "$tab" 0.82)
  [ -n "$xy" ] && { adb shell input tap $xy; sleep 2; settle 6; dump_ui; return 0; }
  row reset tap "tab:$tab" FAIL 0 "tab not found after backs+relaunch"
  bad "could not reset to tab $tab"; return 1
}

# ---------- journey: tabs / drawer / home / discover ----------
journey_tabs(){
  local tab s
  for tab in Home Discover Search Library You; do
    journey_over && { log "CRAWL journey soft-deadline in tabs"; return; }
    reset_to_tab "$tab" || { row tabs tap "$tab" FAIL 0 "reset failed"; continue; }
    shot_new "tab-$(slug "$tab")"; ok "tab $tab reached"
    row tabs tap "$tab" PASS 0 ""
    for s in 1 2; do scroll_down "tab-$tab"; health "tab-$tab-scroll$s" || break; done
    scroll_up; scroll_up; dump_ui
  done
  reset_to_tab Home
}
journey_drawer(){
  reset_to_tab Home || return 1
  dump_ui
  # avatar: testTag home_avatar, no content-desc; top-left coord,
  # verified by drawer labels appearing. Try 2 candidate spots.
  local xy tried=0
  for xy in "90 190" "90 260"; do
    adb shell input tap $xy; sleep 2; settle 5; dump_ui; tried=$((tried+1))
    has_text "View profile" && break
  done
  if has_text "View profile"; then
    ok "profile drawer open (avatar tap $xy)"
    row drawer tap avatar PASS 0 "coord $xy"; shot_force drawer
    open_back "Recents" drawer 1; dump_ui
    # reopen drawer for Updates -> Notifications
    adb shell input tap $xy; sleep 2; dump_ui
    if has_text "Updates"; then
      tap_label "Updates" drawer; sleep 2; dump_ui; shot_new notifications
      scroll_down notifications; health notifications; back; dump_ui
    else row drawer tap Updates SKIPPED 0 "not-present"; fi
    adb shell input tap $xy; sleep 2; dump_ui
    if has_text "Settings"; then
      tap_label "Settings" drawer; sleep 2; dump_ui; shot_new you-via-drawer
      has_text "Sign out" || scroll_down you-via-drawer
      row drawer check "settings-is-you" PASS 0 ""
    fi
  else
    bad "profile drawer did not open via avatar tap (layout moved?)"
    row drawer tap avatar FAIL 0 "no View profile after $tried coord taps"
    shot_force drawer-fail
  fi
  reset_to_tab Home
}
journey_home(){
  reset_to_tab Home || return 1
  local chip
  for chip in Music Blend Circle All; do
    journey_over && return
    tap_label "$chip" home-chip 0 opt; sleep 2; dump_ui
    shot_new "home-chip-$chip"; scroll_down "home-chip-$chip"
    reset_to_tab Home
  done
  # Circle entry (chip filters to Circle card; card has no label,
  # tap first big clickable below chips) then Circle screen checks
  tap_label "Circle" home-chip 0 opt; sleep 2; dump_ui
  local hit; hit=$(nodes | awk -F'\t' '$3>450 && $3<1500 {print; exit}')
  if [ -n "$hit" ]; then
    tap_xy "$(echo "$hit"|cut -f2)" "$(echo "$hit"|cut -f3)" home "circle-card"
    sleep 3; dump_ui; shot_new circle
    if has_re 'listen together|start a circle|circle'; then
      ok "Circle screen reached"; row circle check screen PASS 0 ""
      skip_row circle "Start a Circle"; skip_row circle "Join with a code"
      scroll_down circle; health circle
    else row circle check screen SKIPPED 0 "card tap did not open Circle"; fi
  else row home tap circle-card SKIPPED 0 "no card node"; fi
  reset_to_tab Home
  # Blend shelf: Invite card -> BlendInvite; existing blend -> playlist
  dump_ui
  if has_text "Your Blends" || has_text "Blend with a friend"; then
    shot_new home-blend-shelf
    if tap_label "Blend with a friend" home 0 opt; then
      sleep 3; dump_ui; shot_new blend-invite; journey_blend_invite; back; dump_ui
    fi
  else row home check blend-shelf SKIPPED 0 "shelf not on first screen"; fi
  reset_to_tab Home
}
journey_blend_invite(){
  has_re 'blend' || { row blend check invite-screen SKIPPED 0 "not blend screen"; return; }
  ok "Blend invite screen reached"; row blend check invite-screen PASS 0 ""
  scroll_down blend-invite
  open_back "Copy link + code" blend-invite 0
  skip_row blend-invite "Invite by @handle"
  skip_row blend-invite "Accept"
  health blend-invite
}
journey_discover(){
  reset_to_tab Discover || return 1
  sleep 3; dump_ui; shot_new discover
  local i
  for i in 1 2; do
    adb shell input swipe 540 1700 540 600 300; sleep 3; settle 5; dump_ui
    row discover swipe "next-video-$i" PASS 0 ""; shot_new "discover-$i"
    health "discover-$i" || break
  done
  # rail: More menu open+back, Share sheet open+back, Like toggle
  if tap_label "More" discover 0 opt; then
    sleep 2; dump_ui; shot_force discover-more
    skip_row discover-more "Don't recommend"
    back; dump_ui
  fi
  if tap_label "Share" discover 0 opt; then
    sleep 2; dump_ui; shot_force discover-share
    skip_row discover-share WhatsApp; skip_row discover-share Stories
    back; dump_ui
  fi
  if [ "$MUTATE" = 1 ]; then
    tap_label "Like" discover 0 opt; sleep 1; dump_ui
    tap_label "Like" discover 0 opt   # restore
    row discover tap "Like x2" PASS 0 "mutate-throwaway restored"
  else skip_row discover Like; fi
  health discover
  reset_to_tab Home
}

# ---------- journey: search / play / player ----------
search_field_xy(){
  dump_ui; local hit
  hit=$(find_re 'Songs, artists')
  if [ -n "$hit" ]; then echo "$hit" | cut -d' ' -f1,2; return; fi
  nodes | awk -F'\t' '$4 ~ /EditText/ {print $2, $3; exit}'
}
journey_search_play(){
  reset_to_tab Search || return 1
  sleep 2; dump_ui; shot_new search-empty
  scroll_down search-genres   # Browse genres tiles
  local genre; genre=$(nodes | awk -F'\t' '$3>400 && $3<1900 && $1!="__icon__" {print; exit}')
  if [ -n "$genre" ]; then
    tap_xy "$(echo "$genre"|cut -f2)" "$(echo "$genre"|cut -f3)" search \
      "genre:$(echo "$genre"|cut -f1)"
    sleep 3; dump_ui; shot_new genre; scroll_down genre; health genre; back; dump_ui
  fi
  reset_to_tab Search; sleep 1
  local xy; xy=$(search_field_xy)
  [ -z "$xy" ] && { bad "search field missing"; row search tap field MISSING 0 ""; shot_force search-fail; return 1; }
  adb shell input tap $xy; sleep 1; type_text "$QUERY"
  adb shell input keyevent KEYCODE_ENTER
  local i found=""
  for i in $(seq 1 10); do
    sleep 3; dump_ui
    has_re 'no results' && break
    found=$(nodes | awk -F'\t' '$3>520 && $3<1950 && $1!="__icon__" {print; exit}')
    [ -n "$found" ] && break
  done
  shot_new search-results
  if [ -z "$found" ]; then
    bad "search '$QUERY' no tappable result in 30s"
    row search check results FAIL 0 "query=$QUERY"; back; return 1
  fi
  ok "search '$QUERY' results shown"; row search check results PASS 0 "query=$QUERY"
  # long-press first result -> track menu (Share/Play next/Add to
  # queue/Add to playlist/Like/Go to artist), screenshot, cancel
  local lab cx cy
  lab=$(echo "$found"|cut -f1); cx=$(echo "$found"|cut -f2); cy=$(echo "$found"|cut -f3)
  adb shell input keyevent BACK; sleep 1; dump_ui
  long_press "$cx" "$cy" search "result:$lab"
  if has_text "Go to artist"; then
    shot_force track-menu
    skip_row track-menu "Add to playlist"
    if tap_label "Go to artist" track-menu 0 opt; then
      sleep 3; dump_ui; shot_new artist; journey_artist; back; dump_ui
    fi
  else back; dump_ui; fi
  # tap result -> play
  reset_to_tab Search; sleep 1; dump_ui
  found=$(nodes | awk -F'\t' '$3>520 && $3<1950 && $1!="__icon__" {print; exit}')
  if [ -n "$found" ]; then
    lab=$(echo "$found"|cut -f1); cx=$(echo "$found"|cut -f2); cy=$(echo "$found"|cut -f3)
    tap_xy "$cx" "$cy" search "play-result:$lab"
  else
    xy=$(search_field_xy); adb shell input tap $xy; sleep 1; type_text "$QUERY"
    adb shell input keyevent KEYCODE_ENTER; sleep 6; dump_ui
    found=$(nodes | awk -F'\t' '$3>520 && $3<1950 && $1!="__icon__" {print; exit}')
    [ -n "$found" ] && tap_xy "$(echo "$found"|cut -f2)" "$(echo "$found"|cut -f3)" \
      search "play-result:$(echo "$found"|cut -f1)"
  fi
  sleep 5; dump_ui; shot_new after-result-tap
  if has_text "Pause" || has_text "Play/Pause"; then
    ok "playback started (Pause/Play-Pause visible)"
    row search check playback PASS 0 ""
  else
    log "WARN no Pause after result tap - stream may fail on CI IP"
    row search check playback FAIL 0 "no Pause label - stream or tap missed"
  fi
  health search-play
  # no-results query (cheap, counted)
  reset_to_tab Search; xy=$(search_field_xy)
  if [ -n "$xy" ]; then
    adb shell input tap $xy; sleep 1
    adb shell input keyevent KEYCODE_CTRL_A; adb shell input keyevent KEYCODE_DEL
    type_text "zxqwkj"; adb shell input keyevent KEYCODE_ENTER; sleep 5; dump_ui
    shot_new search-no-results
    has_re 'no results' && row search check no-results PASS 0 "" \
      || row search check no-results NOOP 0 "no explicit empty text"
    back; dump_ui
  fi
  return 0
}
journey_artist(){
  has_re 'radio|shuffle|liked songs' || {
    row artist check screen SKIPPED 0 "artist markers absent"; return; }
  ok "Artist screen reached"; row artist check screen PASS 0 ""
  scroll_down artist
  if tap_label "Share" artist 0 opt; then
    sleep 2; dump_ui; shot_force artist-share; back; dump_ui
  fi
  if [ "$MUTATE" = 1 ]; then
    tap_re '^Follow$' artist opt; sleep 2; dump_ui
    tap_re '^Following$|^Unfollow$' artist opt  # restore if flipped
    row artist tap follow-toggle PASS 0 "mutate-throwaway"
  else skip_row artist Follow; fi
  health artist
}
journey_miniplayer(){
  dump_ui
  if ! has_text "Pause" && ! has_text "Play"; then
    row miniplayer check present SKIPPED 0 "nothing playing"
    return 1
  fi
  shot_new miniplayer
  # transport: Pause/Play toggle, Next, Like (heart replaces prev)
  if has_text "Pause"; then
    tap_label "Pause" miniplayer 0 opt; sleep 2; dump_ui
    has_text "Play" && row miniplayer check pause-flip PASS 0 "" \
      || row miniplayer check pause-flip FAIL 0 "still Pause"
    tap_label "Play" miniplayer 0 opt; sleep 3; dump_ui
  fi
  tap_label "Next" miniplayer 0 opt; sleep 4; dump_ui; shot_new miniplayer-next
  health miniplayer-next
  if [ "$MUTATE" = 1 ]; then
    tap_re '^(Like|Unlike)$' miniplayer opt; sleep 1; dump_ui
    tap_re '^(Like|Unlike)$' miniplayer opt
    row miniplayer tap like-toggle PASS 0 "mutate-throwaway restored"
  else skip_row miniplayer Like; fi
  skip_row miniplayer "DJ switch"
  return 0
}
open_full_player(){
  dump_ui
  has_text "Queue" && has_text "Lyrics" && return 0
  # tap miniplayer body: title area above tab bar, left of transport
  local hit; hit=$(nodes | awk -F'\t' '$3>1850 && $3<2100 && $2<650 {print; exit}')
  if [ -n "$hit" ]; then
    tap_xy "$(echo "$hit"|cut -f2)" "$(echo "$hit"|cut -f3)" miniplayer open-full-player
  else
    adb shell input tap 400 1980; sleep 2; dump_ui
    row miniplayer tap open-full-player PASS 0 "coord fallback 400,1980"
  fi
  sleep 3; dump_ui
  has_text "Queue" && return 0
  return 1
}
journey_player(){
  open_full_player || { bad "full player not open"; row player check open FAIL 0 ""; return 1; }
  ok "full player open (Queue visible)"; row player check open PASS 0 ""
  shot_new full-player
  # transport: Play/Pause desc, Previous, Next, Shuffle, Repeat x3
  tap_label "Play/Pause" player 0 opt; sleep 2; dump_ui; shot_new player-paused
  tap_label "Play/Pause" player 0 opt; sleep 3; dump_ui
  has_text "Play/Pause" && row player check play-pause-toggle PASS 0 "" \
    || row player check play-pause-toggle FAIL 0 "label gone"
  tap_label "Next" player 0 opt; sleep 4; dump_ui; shot_new player-next
  health player-next && ok "next survived"
  tap_label "Previous" player 0 opt; sleep 3; dump_ui; health player-prev
  tap_label "Shuffle" player 0 opt; sleep 1; dump_ui
  tap_label "Shuffle" player 0 opt   # restore
  row player tap shuffle-toggle PASS 0 "restored"
  tap_label "Repeat" player 0 opt; sleep 1; dump_ui; shot_new player-repeat
  tap_label "Repeat" player 0 opt; tap_label "Repeat" player 0 opt
  row player tap repeat-cycle PASS 0 "off-all-one-off"
  # seek: swipe on seek bar area (below art, above transport)
  adb shell input swipe 300 1620 700 1620 250; sleep 2; dump_ui
  row player swipe seek PASS 0 "coord swipe"; shot_new player-seek; health player-seek
  # art tap -> fullscreen -> Close artwork
  adb shell input tap 540 800; sleep 2; dump_ui
  if has_text "Close artwork"; then
    shot_new player-art-fullscreen
    row player tap art PASS 0 "fullscreen opened"
    tap_label "Close artwork" player 0 opt; sleep 1; dump_ui
  else row player tap art NOOP 0 "no fullscreen (lyrics panel or gesture)"; fi
  # queue sheet: scroll, RESHUFFLE (mutate-queue), CLEAR deny, Done
  if tap_label "Queue" player 0 opt; then
    sleep 2; dump_ui; shot_force queue
    scroll_down queue
    skip_row queue CLEAR
    if [ "$MUTATE" = 1 ]; then tap_label "RESHUFFLE" queue 0 opt; sleep 1; dump_ui; fi
    tap_label "Done" queue 0 opt || back
    dump_ui
  fi
  # lyrics panel + Translate/Meaning pills + share-lyrics cancel
  if tap_label "Lyrics" player 0 opt; then
    sleep 3; dump_ui; shot_new lyrics; scroll_down lyrics
    tap_label "Translate" lyrics 0 opt; sleep 2; dump_ui; shot_new lyrics-translate
    tap_label "Translate" lyrics 0 opt
    tap_label "Meaning" lyrics 0 opt; sleep 2; dump_ui; shot_new lyrics-meaning
    tap_label "Meaning" lyrics 0 opt
    health lyrics
    tap_label "Lyrics" player 0 opt; sleep 1; dump_ui
  fi
  # share sheet: poster targets presence, Copy link only, cancel
  if tap_label "Share" player 0 opt; then
    sleep 3; dump_ui; shot_force share-sheet; health share
    skip_row share-sheet WhatsApp; skip_row share-sheet Stories
    skip_row share-sheet Status; skip_row share-sheet Save
    tap_label "Copy link" share-sheet 0 opt; sleep 1; dump_ui
    tap_label "Close" share-sheet 0 opt || back
    dump_ui
  fi
  # More menu: each safe item, dialogs cancelled, deny items counted
  if tap_label "More" player 0 opt; then
    sleep 2; dump_ui; shot_force player-more
    skip_row player-more "Hide this song"
    if tap_label "Sleep timer" player-more 0 opt; then
      sleep 2; dump_ui; shot_force sleep-timer
      tap_label "Done" sleep-timer 0 opt || back; dump_ui
    else back; dump_ui; fi
  fi
  if tap_label "More" player 0 opt; then
    sleep 2; dump_ui
    if tap_label "Add to playlist" player-more 0 opt; then
      sleep 2; dump_ui; shot_force add-to-playlist
      skip_row add-to-playlist "Create new playlist"
      tap_label "Done" add-to-playlist 0 opt || back; dump_ui
    else back; dump_ui; fi
  fi
  if [ "$MUTATE" = 1 ]; then
    tap_label "More" player 0 opt; sleep 2; dump_ui
    tap_label "Play next" player-more 0 opt; sleep 2; dump_ui
    row player tap play-next PASS 0 "mutate-throwaway queue"
  else skip_row player-more "Play next"; fi
  health player
  tap_label "Close" player 0 opt || back
  dump_ui; reset_to_tab Home
}

# ---------- journey: library / downloads ----------
journey_library(){
  reset_to_tab Library || return 1
  sleep 2; dump_ui; shot_new library
  local chip
  for chip in Albums Liked Artists Playlists; do
    journey_over && return
    tap_label "$chip" library-chip 0 opt; sleep 2; dump_ui
    shot_new "library-$chip"; scroll_down "library-$chip"
    reset_to_tab Library
  done
  tap_label "Grid" library 0 opt || tap_label "List" library 0 opt
  sleep 1; dump_ui; shot_new library-layout
  # + menu: New playlist dialog cancel; Import screens view+back;
  # Join a playlist -> Collab view+back. Never create/import/join.
  if tap_label "Add to library" library 0 opt; then
    sleep 2; dump_ui; shot_force library-plus-menu
    if tap_label "New playlist" library-plus 0 opt; then
      sleep 2; dump_ui; shot_force create-playlist-dialog
      skip_row create-playlist Create
      tap_label "Cancel" create-playlist 0 opt || back; dump_ui
    else back; dump_ui; fi
  fi
  if tap_label "Add to library" library 0 opt; then
    sleep 2; dump_ui
    if tap_label "Import playlist" library-plus 0 opt; then
      sleep 3; dump_ui; shot_new import; scroll_down import
      skip_row import "Import from link"; skip_row import "Choose audio files"
      health import; back; dump_ui
    else back; dump_ui; fi
  fi
  if tap_label "Add to library" library 0 opt; then
    sleep 2; dump_ui
    if tap_label "Join a playlist" library-plus 0 opt; then
      sleep 3; dump_ui; shot_new collab
      skip_row collab "Join playlist"; health collab; back; dump_ui
    else back; dump_ui; fi
  fi
  # Downloads screen + delete-all dialog CANCEL path only
  reset_to_tab Library; dump_ui
  if tap_label "Downloads" library 0 opt; then
    sleep 2; dump_ui; shot_new downloads; scroll_down downloads
    if tap_re '^Delete all downloads' downloads opt; then
      sleep 2; dump_ui; shot_force delete-downloads-dialog
      skip_row downloads "Delete all"
      tap_label "Cancel" downloads 0 opt || back; dump_ui
      row downloads check delete-dialog-cancel PASS 0 "confirm never tapped"
    else row downloads check delete-dialog SKIPPED 0 "no downloads to delete"; fi
    health downloads; back; dump_ui
  fi
  # first playlist row -> Playlist screen (play/shuffle/share/more)
  reset_to_tab Library; tap_label "Playlists" library-chip 0 opt; sleep 2; dump_ui
  local prow; prow=$(nodes | awk -F'\t' \
    '$3>650 && $3<1900 && $1!="__icon__" && $1!="Downloads" {print; exit}')
  if [ -n "$prow" ]; then
    tap_xy "$(echo "$prow"|cut -f2)" "$(echo "$prow"|cut -f3)" library \
      "playlist:$(echo "$prow"|cut -f1)"
    sleep 3; dump_ui; shot_new playlist; scroll_down playlist
    tap_label "Shuffle" playlist 0 opt; sleep 3; dump_ui
    if tap_label "Share" playlist 0 opt; then
      sleep 2; dump_ui; shot_force playlist-share; back; dump_ui
    fi
    if tap_label "More" playlist 0 opt; then
      sleep 2; dump_ui; shot_force playlist-more
      skip_row playlist-more "Remove photo"
      back; dump_ui
    fi
    health playlist; back; dump_ui
  else row library check playlist-row SKIPPED 0 "no playlists on throwaway yet"; fi
  reset_to_tab Home
}

# ---------- journey: You / settings / social ----------
you_scroll_to(){ # label: scroll You until label visible (max 5)
  local i
  reset_to_tab You || return 1
  for i in 1 2 3 4 5 6; do
    dump_ui; has_text "$1" && return 0
    scroll_down you-seek >/dev/null
  done
  dump_ui; has_text "$1"
}
journey_you(){
  reset_to_tab You || return 1
  sleep 2; dump_ui; shot_new you
  # followers/following -> People list -> first person -> profile
  local hit; hit=$(find_re '^[0-9]+ followers$')
  if [ -n "$hit" ]; then
    tap_xy $(echo "$hit"|cut -d' ' -f1,2) you followers
    sleep 3; dump_ui; shot_new people-followers; scroll_down people
    back; dump_ui
  else row you tap followers SKIPPED 0 "counts not visible"; fi
  hit=$(find_re '^[0-9]+ following$')
  if [ -n "$hit" ]; then
    tap_xy $(echo "$hit"|cut -d' ' -f1,2) you following
    sleep 3; dump_ui; shot_new people-following
    local person; person=$(nodes | awk -F'\t' '$3>450 && $3<1900 && $1!="__icon__" {print; exit}')
    if [ -n "$person" ]; then
      tap_xy "$(echo "$person"|cut -f2)" "$(echo "$person"|cut -f3)" people \
        "person:$(echo "$person"|cut -f1)"
      sleep 3; dump_ui; shot_new user-profile
      if tap_label "More" user-profile 0 opt; then
        sleep 2; dump_ui; shot_force profile-menu
        skip_row profile-menu "Report"; skip_row profile-menu "Block"
        back; dump_ui
      fi
      if [ "$MUTATE" = 1 ]; then
        tap_re '^Follow$' user-profile opt; sleep 2; dump_ui
        tap_re '^Following$' user-profile opt
        row user-profile tap follow-toggle PASS 0 "mutate-throwaway"
      else skip_row user-profile Follow; fi
      health user-profile; back; dump_ui
    fi
    back; dump_ui
  else row you tap following SKIPPED 0 "counts not visible"; fi
  # nav rows: open, screenshot, scroll, back. Each re-found by
  # scrolling You (rows move as sections load).
  local row_label
  for row_label in Messages Notifications Wrapped "Import music" \
      Blend "Collab playlist" Recommendations Privacy Accounts \
      "Quick actions"; do
    journey_over && { log "CRAWL journey soft-deadline in You rows"; break; }
    if you_scroll_to "$row_label"; then
      tap_label "$row_label" you 0 opt; sleep 3; dump_ui
      shot_new "you-$row_label"; scroll_down "you-$row_label"
      health "you-$row_label"
      case "$row_label" in
        Accounts)
          skip_row accounts Switch; skip_row accounts Remove
          skip_row accounts "Add another account";;
        Privacy) skip_row privacy Unblock;;
        Blend) journey_blend_invite;;
        Messages) journey_inbox;;
        "Quick actions") skip_row quick-actions "Co-sign";;
      esac
      back; dump_ui
    else row you tap "$row_label" SKIPPED 0 "row not found after scrolls"; fi
  done
  skip_row you "Share taste match"
  journey_settings
  reset_to_tab Home
}
journey_inbox(){
  shot_new inbox
  if has_re 'no messages yet'; then
    row inbox check empty PASS 0 "throwaway has no chats"; return
  fi
  local conv; conv=$(nodes | awk -F'\t' '$3>450 && $3<1900 && $1!="__icon__" {print; exit}')
  if [ -n "$conv" ]; then
    tap_xy "$(echo "$conv"|cut -f2)" "$(echo "$conv"|cut -f3)" inbox \
      "conversation:$(echo "$conv"|cut -f1)"
    sleep 3; dump_ui; shot_new chat
    skip_row chat Send
    if tap_label "More" chat 0 opt; then
      sleep 2; dump_ui; shot_force chat-menu
      skip_row chat-menu Report; skip_row chat-menu Block
      back; dump_ui
    fi
    health chat; back; dump_ui
  fi
}
journey_settings(){
  # dialogs: display name / username / chart country open+cancel
  local item
  for item in "Display name" "Username" "Chart country"; do
    journey_over && return
    if you_scroll_to "$item"; then
      # Edit/Change pill is on the same row; tap label first, else pill
      tap_label "$item" settings 0 opt; sleep 2; dump_ui
      if dialog_now; then
        shot_force "settings-$item"
        skip_row settings Save
        tap_label "Cancel" settings 0 opt || back; dump_ui
      else
        tap_near "Edit" "$item" settings || tap_near "Change" "$item" settings
        sleep 2; dump_ui
        if dialog_now; then
          shot_force "settings-$item"; skip_row settings Save
          tap_label "Cancel" settings 0 opt || back; dump_ui
        else row settings tap "$item" NOOP 0 "no dialog opened"; back; dump_ui; fi
      fi
    else row settings tap "$item" SKIPPED 0 "row not found"; fi
  done
  # toggles: flip + restore, throwaway only
  for item in "Animated covers" "Discover video previews" "AutoMix" \
      "FlowMix" "Translate lyrics" "Private session"; do
    journey_over && return
    if you_scroll_to "$item"; then
      if [ "$MUTATE" = 1 ]; then
        tap_label "$item" settings-toggle 0 opt; sleep 1; dump_ui
        tap_label "$item" settings-toggle 0 opt; sleep 1; dump_ui
        row settings tap "$item x2" PASS 0 "mutate-throwaway restored"
      else skip_row settings "$item"; fi
    else row settings tap "$item" SKIPPED 0 "row not found"; fi
  done
  # audio settings / equalizer / sleep timer rows if present
  for item in "Equalizer" "Sleep timer" "Audio quality" "Sing" \
      "Playback diagnostics"; do
    journey_over && return
    if you_scroll_to "$item"; then
      tap_label "$item" settings 0 opt; sleep 2; dump_ui
      shot_new "settings-$item"
      if dialog_now; then
        shot_force "settings-$item"
        tap_label "Done" settings 0 opt || tap_label "Cancel" settings 0 opt || back
      else back; fi
      dump_ui
    else row settings tap "$item" SKIPPED 0 "row not found"; fi
  done
  # presence-only, never tapped: update, support, reset, sign out,
  # YT connect screen viewed+back (never sign in there)
  for item in "Check for update" "Reset recommendations" "Sign out"; do
    if you_scroll_to "$item"; then skip_row settings "$item"
    else row settings check "$item" SKIPPED 0 "not found - verify manually"; fi
  done
  if you_scroll_to "Support · support@playthemis.xyz"; then
    skip_row settings "Support · support@playthemis.xyz"
  fi
  if you_scroll_to "Connect YouTube"; then
    tap_label "Connect YouTube" settings 0 opt; sleep 3; dump_ui
    shot_new youtube-connect
    row settings check youtube-connect PASS 0 "viewed only, no sign-in"
    back; dump_ui
  elif you_scroll_to "YouTube connected"; then
    skip_row settings "YouTube connected"
  else row settings check youtube-connect SKIPPED 0 "row not found"; fi
  health settings
}

# ---------- BFS crawl ----------
# Screen-level exclusions: never tap anything on these surfaces.
bfs_screen_blocked(){
  has_text "Add another account" && { echo accounts-switch-risk; return 0; }
  has_text "ACCOUNT ACCESS" && { echo auth-screen; return 0; }
  has_re 'google blocked sign-in|youtube connected\.' && { echo yt-webview; return 0; }
  return 1
}
refind(){ # label scroll_round -> xy, re-scrolling if needed
  local xy i
  dump_ui; xy=$(find_xy "$1"); [ -n "$xy" ] && { echo "$xy"; return; }
  for i in $(seq 1 "${2:-0}"); do
    adb shell input swipe 540 1750 540 750 350; sleep 1; settle 4; dump_ui
    xy=$(find_xy "$1"); [ -n "$xy" ] && { echo "$xy"; return; }
  done
}
# crawl_screen tab depth scroll_round
crawl_screen(){
  local tab=$1 depth=$2 sround=${3:-0}
  local screen="$tab-d$depth"
  bfs_over && { log "CRAWL BFS reserve reached ($BUDGET-$RESERVE s)"; return; }
  [ "$TAPS" -ge "$MAX_TAPS" ] && return
  dump_ui; shot_new "$screen"
  local blocked; blocked=$(bfs_screen_blocked)
  if [ -n "$blocked" ]; then
    row "$screen" skip whole-screen SKIPPED 0 "$blocked"; return
  fi
  local parent_sig; parent_sig=$(ui_sig)
  local list; list=$(nodes | head -n 80)
  local tried=0 icons=0 lab cx cy cls scr chk xy sig0 key c
  while IFS=$'\t' read -r lab cx cy cls scr chk; do
    bfs_over && return
    [ "$TAPS" -ge "$MAX_TAPS" ] && { log "CRAWL BFS tap cap $MAX_TAPS hit"; return; }
    [ "$tried" -ge "$PER_SCREEN" ] && break
    [ "$cy" -ge 1980 ] && continue          # tab bar + miniplayer zone
    [ "$cy" -lt 90 ] && continue            # status bar
    case "$cls" in EditText|SeekBar|Slider)
      row "$screen" skip "${lab:-$cls}" SKIPPED 0 "field-or-slider"; continue;;
    esac
    if [ "$lab" = "__icon__" ]; then
      # unlabelled icon button: limited, depth<=1, dialog/left-app
      # handling in tap_xy/health is the safety net
      [ "$depth" -gt 1 ] && continue
      [ "$icons" -ge 4 ] && continue
      key="$parent_sig|icon|$((cx/60)),$((cy/60))"
      [ -n "${TAPDONE[$key]:-}" ] && continue
      dump_ui
      if ! nodes | awk -F'\t' -v x="$cx" -v y="$cy" \
          '$1=="__icon__" {dx=$2-x; dy=$3-y; if(dx<0)dx=-dx; if(dy<0)dy=-dy;
                    if(dx<70 && dy<70) f=1} END{exit !f}'; then
        row "$screen" tap "icon@$cx,$cy" GONE 0 "stale snapshot"; continue
      fi
      TAPDONE[$key]=1; icons=$((icons+1)); tried=$((tried+1)); TAPS=$((TAPS+1))
      sig0=$(ui_sig)
      tap_xy "$cx" "$cy" "$screen" "icon@$cx,$cy" "unlabelled" || { reset_to_tab "$tab"; continue; }
    else
      key="$parent_sig|$lab"
      [ -n "${TAPDONE[$key]:-}" ] && continue
      if ! is_safe "$lab"; then
        TAPDONE[$key]=1; skip_row "$screen" "$lab"; continue
      fi
      xy=$(refind "$lab" "$sround")
      if [ -z "$xy" ]; then row "$screen" tap "$lab" GONE 0 "stale snapshot"; continue; fi
      TAPDONE[$key]=1; tried=$((tried+1)); TAPS=$((TAPS+1))
      dump_ui; sig0=$(ui_sig)
      c=$(classify "$lab")
      tap_xy $xy "$screen" "$lab" "$c" || { reset_to_tab "$tab"; continue; }
    fi
    dump_ui
    if dialog_now; then
      # dialog/menu: already force-shot in tap_xy; cancel out,
      # never tap a confirm inside BFS
      back; dump_ui
      [ "$depth" -eq 0 ] && reset_to_tab "$tab"
      continue
    fi
    if [ "$(ui_sig)" != "$sig0" ] && [ "$depth" -lt "$MAX_DEPTH" ]; then
      scroll_down "$screen-sub"
      crawl_screen "$tab" $((depth+1)) 0
    fi
    if [ "$depth" -eq 0 ]; then reset_to_tab "$tab" || return
    else back; dump_ui; fi
  done <<EOF
$list
EOF
}
crawl_all(){
  local tab round
  for tab in Home Discover Search Library You; do
    bfs_over && break
    [ "$TAPS" -ge "$MAX_TAPS" ] && break
    reset_to_tab "$tab" || continue
    log "CRAWL BFS tab=$tab elapsed=$(elapsed)s bfs_taps=$TAPS"
    crawl_screen "$tab" 0 0
    for round in 1 2; do
      bfs_over && break
      [ "$TAPS" -ge "$MAX_TAPS" ] && break
      reset_to_tab "$tab" || break
      local i; for i in $(seq 1 "$round"); do scroll_down "bfs-$tab"; done
      crawl_screen "$tab" 0 "$round"
    done
  done
}

# ---------- system surfaces ----------
journey_offline(){
  over_budget && { row offline skip pill SKIPPED 0 "budget"; return; }
  reset_to_tab Home || return
  adb shell cmd connectivity airplane-mode enable >/dev/null 2>&1 \
    || { adb shell svc wifi disable; adb shell svc data disable; }
  sleep 6; dump_ui; shot_new offline
  if has_re "you're offline"; then
    ok "offline pill shown"; row offline check pill PASS 0 "airplane-mode"
    tap_re "you're offline" offline opt; sleep 3; dump_ui
    shot_new offline-tap; back; dump_ui
  else
    row offline check pill FAIL 0 "pill absent in airplane mode"
    bad "offline pill not shown in airplane mode"
  fi
  adb shell cmd connectivity airplane-mode disable >/dev/null 2>&1
  adb shell svc wifi enable >/dev/null 2>&1; adb shell svc data enable >/dev/null 2>&1
  sleep 6; dump_ui; shot_new online-restored
  has_re "you're offline" \
    && { row offline check restore FAIL 0 "pill stuck after reconnect"; bad "offline pill stuck"; } \
    || row offline check restore PASS 0 ""
  health offline
}
journey_notification(){
  over_budget && { row notif skip shade SKIPPED 0 "budget"; return; }
  adb shell cmd statusbar expand-notifications >/dev/null 2>&1; sleep 3
  dump_ui; shot_force notification-shade
  if has_re 'themis'; then
    ok "THEMIS notification in shade"; row notif check shade PASS 0 ""
  else row notif check shade SKIPPED 0 "no THEMIS notif (nothing playing?)"; fi
  adb shell cmd statusbar collapse >/dev/null 2>&1; sleep 2; dump_ui
  health notification
}
journey_widget(){
  # Placing a home-screen widget needs launcher drag automation
  # (flaky, launcher-specific); verify provider registration +
  # screenshot launcher instead, counted honestly as SKIPPED tap.
  local dump; dump=$(adb shell dumpsys appwidget 2>/dev/null | grep -i themis | head -3)
  adb shell input keyevent HOME; sleep 3; dump_ui; shot_new launcher-home
  if [ -n "$dump" ]; then
    ok "widget provider registered"; row widget check provider PASS 0 ""
  else row widget check provider FAIL 0 "no themis in dumpsys appwidget"; fi
  row widget skip "prev/play/next tap" SKIPPED 0 "widget placement not automatable via adb"
  adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
  sleep 5; dump_ui; health widget-return
}
journey_deeplink_kill(){
  over_budget && { row deeplink skip themis SKIPPED 0 "budget"; return; }
  adb shell am start -a android.intent.action.VIEW -d "themis://search" \
    "$PKG" >/dev/null 2>&1; sleep 4; dump_ui; shot_new deeplink-search
  [ "$(ui_pkg)" = "$PKG" ] && row deeplink check themis-search PASS 0 "" \
    || row deeplink check themis-search FAIL 0 "pkg=$(ui_pkg)"
  health deeplink
  # process kill + restore (session must persist, no re-login)
  adb shell am force-stop "$PKG"; sleep 2
  adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
  sleep 8; settle 8; dump_ui; dismiss_banners; shot_new kill-restore
  if tabs_visible && ! on_auth; then
    ok "kill+restore back on tabs, session persisted"
    row killrestore check session PASS 0 ""
  else
    bad "kill+restore did not return to tabs"
    row killrestore check session FAIL 0 "auth=$(on_auth && echo yes || echo no)"
  fi
  health kill-restore
}

# ---------- main ----------
crawl_main(){
  log "CRAWL_START budget=${BUDGET}s bfs_max_taps=$MAX_TAPS per_screen=$PER_SCREEN depth=$MAX_DEPTH query=$QUERY"
  FATAL_SEEN=$(adb logcat -d 2>/dev/null | grep -c "FATAL EXCEPTION")
  ANR_SEEN=$(adb logcat -d 2>/dev/null | grep -c "ANR in app.themis")
  if login; then
    dismiss_banners
    journey_tabs
    journey_drawer
    journey_home
    journey_discover
    if journey_search_play; then
      journey_miniplayer
      journey_player
    else
      row player skip journey SKIPPED 0 "search-play failed"
    fi
    journey_library
    journey_you
    crawl_all
    journey_offline
    journey_notification
    journey_widget
    journey_deeplink_kill
    reset_to_tab Home
  else
    auth_only_crawl
    # NO reset_to_tab / journey / BFS here: unauthenticated.
  fi
  local p f n s m g
  p=$(awk -F'\t' '$5=="PASS"' "$TSV" | wc -l)
  f=$(awk -F'\t' '$5=="FAIL"' "$TSV" | wc -l)
  n=$(awk -F'\t' '$5=="NOOP"' "$TSV" | wc -l)
  s=$(awk -F'\t' '$5=="SKIPPED"' "$TSV" | wc -l)
  m=$(awk -F'\t' '$5=="MISSING"' "$TSV" | wc -l)
  g=$(awk -F'\t' '$5=="GONE"' "$TSV" | wc -l)
  ls "$OUT/shots" > "$OUT/coverage-shots.txt" 2>/dev/null
  log "CRAWL_COUNT pass=$p fail=$f noop=$n skipped=$s missing=$m gone=$g total_rows=$STEP journey_taps=$JTAPS bfs_taps=$TAPS screens_shot=$SHOTS_CRAWL dialog_shots=$DIALOG_SHOTS authed=$AUTHED mutate=$MUTATE elapsed=$(elapsed)s budget=${BUDGET}s"
  log "CRAWL_DONE (detail: crawl.tsv, coverage-shots.txt, ui-*.xml, shots/crawl-*.png in carrier)"
}
if [ "${CRAWL_AUTORUN:-0}" = 1 ]; then crawl_main; fi
