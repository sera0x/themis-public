#!/usr/bin/env bash
# THEMIS Android FULL emulator UI crawler — DRAFT, Dec 31.
# Extension for android-native/ci-emu-dec31.sh. NOT standalone in CI:
# it is SOURCED by that script after boot+install+launch (02-settled),
# inheriting: OUT SUM log ok bad shot dumpui PASS FAIL W H, adb on PATH,
# app installed+foregrounded, animations off. It then:
#   1. logs in with the test account (env, never printed),
#   2. runs a scripted journey (tabs, scroll, search, play/pause/next/
#      previous, full player, queue, lyrics, share sheet, library,
#      circle, blend, profile/settings),
#   3. BFS-crawls every SAFE clickable on every reached screen
#      (depth<=2 per tab), screenshot on every NEW screen signature,
#   4. counts PASS/FAIL/NOOP per tap, detects FATAL/process death/
#      ANR-dialog/left-the-app/stuck-loading after every tap.
# Fail-soft like the parent: never exits the parent, never prints
# secrets, bounded by a wall-clock budget so CI cannot hang.
#
# Env (all optional except login):
#   THEMIS_TEST_USER / THEMIS_TEST_PASSWORD  test account (CI secrets,
#       already exist for iOS; android-proof.yml must pass them to the
#       gradle step — see integration notes in the report)
#   EMU_CRAWL_BUDGET_S=720   hard crawl wall-clock budget
#   EMU_CRAWL_MAX_TAPS=120   BFS tap cap (scripted journey excluded)
#   EMU_CRAWL_PER_SCREEN=12  safe clickables tapped per screen
#   EMU_CRAWL_DEPTH=2        BFS depth from each tab root
#   EMU_QUERY=tems           search term
#   EMU_CRAWL_MUTATE=0       1 = also tap Like/Follow/Download toggles
#                            (mutates the test account; default skip)
set +e

PKG=app.themis.player
CRAWL_T0=$(date +%s)
BUDGET=${EMU_CRAWL_BUDGET_S:-720}
MAX_TAPS=${EMU_CRAWL_MAX_TAPS:-120}
PER_SCREEN=${EMU_CRAWL_PER_SCREEN:-12}
MAX_DEPTH=${EMU_CRAWL_DEPTH:-2}
QUERY=${EMU_QUERY:-tems}
TSV="$OUT/crawl.tsv"; : > "$TSV"
printf 'step\tscreen\taction\tlabel\tresult\tms\n' >> "$TSV"
STEP=0; TAPS=0; SHOTS_CRAWL=0; FATAL_SEEN=0
declare -A VISITED=()   # screen signature -> 1 (screenshot taken)

elapsed(){ echo $(( $(date +%s) - CRAWL_T0 )); }
over_budget(){ [ "$(elapsed)" -ge "$BUDGET" ]; }
row(){ STEP=$((STEP+1)); printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
  "$STEP" "$1" "$2" "$(printf '%s' "$3" | tr '\t\n' '  ' | cut -c1-80)" "$4" "$5" >> "$TSV"; }

# ---------- python uiautomator parser (written once, reused) ----------
# Modes:
#   nodes  <xml>            TSV: label \t cx \t cy \t class \t scrollable
#                           (clickable, enabled, on-screen, in-app only)
#   find   <xml> <label> [min_y_frac]   "cx cy" of first exact text/desc
#   findre <xml> <regex>    "cx cy label" of first text/desc match
#   sig    <xml>            stable signature hash of visible labels
#   texts  <xml>            all visible text/desc, one per line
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
    print('\n'.join(seen[:120]))
elif mode == 'sig':
    labs = sorted({label(n) for n in nodes if label(n)})
    print(hashlib.md5('|'.join(labs).encode()).hexdigest()[:12])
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
        # Compose often puts the label on a non-clickable child of the
        # clickable parent; adopt the first labelled descendant.
        if not lab:
            for d in n.iter('node'):
                if d is not n and label(d): lab = label(d); break
        key = (lab, cx//40, cy//40)
        if key in seen: continue
        seen.add(key)
        out.append((lab, cx, cy, n.get('class','').split('.')[-1],
                    n.get('scrollable','false')))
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
        # prefer clickable node, then lowest on screen (tab bar / submit)
        score = (n.get('clickable') == 'true', cy)
        if best is None or score > best[0]: best = (score, cx, cy, t)
    if best: print(best[1], best[2], best[3])
PY

# dump_ui <name> : fresh dump to $OUT/ui-cur.xml, 3 retries.
# uiautomator fails with "could not get idle state" mid-animation and
# during video/animated art; a stale xml is worse than a retry.
dump_ui(){
  local i
  for i in 1 2 3; do
    if adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 \
       && adb pull /sdcard/ui.xml "$OUT/ui-cur.xml" >/dev/null 2>&1 \
       && [ -s "$OUT/ui-cur.xml" ]; then
      [ -n "$1" ] && cp "$OUT/ui-cur.xml" "$OUT/ui-$1.xml"
      return 0
    fi
    sleep 2
  done
  return 1
}
ui_sig(){ python3 "$OUT/uiparse.py" sig "$OUT/ui-cur.xml" 2>/dev/null; }
ui_texts(){ python3 "$OUT/uiparse.py" texts "$OUT/ui-cur.xml" 2>/dev/null; }
has_text(){ ui_texts | grep -Fxq "$1"; }
find_xy(){ python3 "$OUT/uiparse.py" find "$OUT/ui-cur.xml" "$1" "${2:-0}" 2>/dev/null | cut -d' ' -f1,2; }
find_re(){ python3 "$OUT/uiparse.py" findre "$OUT/ui-cur.xml" "$1" 2>/dev/null; }

# settle <max_s>: poll dumps until signature stable twice or timeout.
# Returns 0 settled, 1 still changing (loading/animation), 2 dump fail.
settle(){
  local max=${1:-8} t0=$(date +%s) prev="" cur="" stable=0
  while [ $(( $(date +%s) - t0 )) -lt "$max" ]; do
    dump_ui || return 2
    cur=$(ui_sig)
    if [ "$cur" = "$prev" ] && [ -n "$cur" ]; then
      stable=$((stable+1)); [ "$stable" -ge 1 ] && return 0
    else stable=0; fi
    prev=$cur; sleep 1
  done
  return 1
}

# shot_new <screen-label>: screenshot only for unseen signatures.
# Every-tap screenshots at 1080x2400 (~0.5-2MB PNG) would bloat the
# carrier APK/artifact by 50-200MB; new-screen-only keeps it ~20-60.
shot_new(){
  local sig; sig=$(ui_sig); [ -z "$sig" ] && return 1
  if [ -z "${VISITED[$sig]:-}" ]; then
    VISITED[$sig]=1; SHOTS_CRAWL=$((SHOTS_CRAWL+1))
    shot "crawl-$(printf '%03d' "$SHOTS_CRAWL")-$1"
    dump_ui "crawl-$(printf '%03d' "$SHOTS_CRAWL")-$1"
  fi
}

# health <context>: crash / death / ANR / left-app check after a tap.
# Returns 0 healthy, 1 recovered-by-relaunch, 2 dead.
health(){
  local ctx="$1" pid focus fatal_now
  if has_text "isn't responding" || ui_texts | grep -qi "keeps stopping"; then
    bad "ANR/crash dialog after $ctx"; shot "anr-$ctx"
    local xy; xy=$(find_xy "Close app"); [ -z "$xy" ] && xy=$(find_xy "Close")
    [ -n "$xy" ] && adb shell input tap $xy; sleep 2
  fi
  pid=$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r')
  if [ -z "$pid" ]; then
    bad "process death after $ctx"
    adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
    sleep 6; dump_ui
    pid=$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r')
    [ -n "$pid" ] && { log "relaunched after death ($ctx)"; return 1; }
    return 2
  fi
  focus=$(adb shell dumpsys activity activities 2>/dev/null \
    | grep -m1 -E 'topResumedActivity|mResumedActivity' | tr -d '\r')
  case "$focus" in
    *themis*) : ;;
    *intentresolver*|*permissioncontroller*|*packageinstaller*)
      log "system sheet over app after $ctx (expected for share/perm)";;
    *) log "WARN focus left app after $ctx: $focus";;
  esac
  fatal_now=$(adb logcat -d 2>/dev/null | grep -c "FATAL EXCEPTION")
  if [ "${fatal_now:-0}" -gt "$FATAL_SEEN" ]; then
    bad "new FATAL EXCEPTION after $ctx (total $fatal_now)"
    FATAL_SEEN=$fatal_now
  fi
  return 0
}

# tap_xy <x> <y> <screen> <label>: tap, settle, classify, count.
# PASS = screen changed or stayed healthy; NOOP = identical signature
# (counted, not failed — many rows are inert); FAIL = health broke.
tap_xy(){
  local x=$1 y=$2 screen=$3 label=$4 t0 sig_before sig_after rc ms
  sig_before=$(ui_sig); t0=$(date +%s%3N)
  adb shell input tap "$x" "$y" >/dev/null 2>&1
  settle 8; sig_after=$(ui_sig)
  ms=$(( $(date +%s%3N) - t0 ))
  health "$screen:$label"; rc=$?
  if [ "$rc" = 2 ]; then row "$screen" tap "$label" FAIL "$ms"; bad "tap $screen/$label process dead"; return 2; fi
  if [ "$sig_after" != "$sig_before" ]; then
    row "$screen" tap "$label" PASS "$ms"; ok "tap $screen/$label -> new screen"
    shot_new "$(echo "$screen-$label" | tr -cs 'A-Za-z0-9' '-' | cut -c1-40)"
  else
    row "$screen" tap "$label" NOOP "$ms"; log "NOOP tap $screen/$label (screen unchanged)"
  fi
  return 0
}

# tap_label <label> <screen> [min_y_frac]: find exact text/desc, tap it.
tap_label(){
  local label=$1 screen=$2 miny=${3:-0} xy
  dump_ui; xy=$(find_xy "$label" "$miny")
  if [ -z "$xy" ]; then
    row "$screen" tap "$label" MISSING 0; bad "label missing on $screen: $label"; return 1
  fi
  tap_xy $xy "$screen" "$label"
}
back(){ adb shell input keyevent BACK; sleep 2; settle 6; dump_ui; }
scroll_down(){ adb shell input swipe 540 1800 540 700 350; sleep 2; settle 6; dump_ui; }

# ---------- safety classification ----------
# DENY: destructive / account-mutating / sends-to-people / money /
# leaves-app. Matched case-insensitively as substring of the label.
DENY_RE='delete|remove|block|report|sign out|log ?out|leave|clear all|disconnect|unsubscribe|cancel|pay|buy|purchase|send|post|invite|join|create|save|export|import|connect|choose|photo library|camera|files|share to|message|follow back|unfollow|hide|don.t recommend|add to|download|later|skip|dismiss|close app|wait|remove photo|change|edit|settings and privacy'
# MUTATE: reversible toggles on the test account; skipped unless
# EMU_CRAWL_MUTATE=1. Play/Pause/Next/Previous are scripted, and also
# allowed in BFS (they only affect playback).
MUTATE_RE='^(like|liked|like song|follow|following|shuffle|repeat|private session|animated covers|full-screen lock art|discover video previews|notifications)$'
is_safe(){
  local lab_lc; lab_lc=$(printf '%s' "$1" | tr 'A-Z' 'a-z')
  [ -z "$lab_lc" ] && return 1                      # unlabelled: skip in BFS
  printf '%s' "$lab_lc" | grep -qE "$DENY_RE" && return 1
  if [ "${EMU_CRAWL_MUTATE:-0}" != 1 ]; then
    printf '%s' "$lab_lc" | grep -qE "$MUTATE_RE" && return 1
  fi
  return 0
}

# type_text <string>: adb input text; space=%s, shell-escape the rest.
# LIMIT: %, &, quotes, non-ASCII in the password will mistype — keep
# the CI test-account password [A-Za-z0-9._-]. Never logs the value.
type_text(){
  local esc; esc=$(printf '%s' "$1" | sed 's/%/%%/g; s/ /%s/g; s/[^A-Za-z0-9._%s-]/\\&/g')
  adb shell input text "$esc" >/dev/null 2>&1; sleep 1
}

# ---------- 1. login ----------
login(){
  log "CRAWL login start (user set: $([ -n "$THEMIS_TEST_USER" ] && echo yes || echo NO))"
  if [ -z "$THEMIS_TEST_USER" ] || [ -z "$THEMIS_TEST_PASSWORD" ]; then
    bad "login skipped: THEMIS_TEST_USER/PASSWORD env not passed to CI"
    return 1
  fi
  settle 10; dump_ui
  has_text "Home" && has_text "Library" && { ok "already logged in"; return 0; }
  # Auth screen: Sign in tab -> Use password -> Use username & password
  # (labels verified in MainActivity.kt:2057,2229,2236).
  tap_label "Sign in" auth
  dump_ui; has_text "Use password" && tap_label "Use password" auth
  dump_ui; has_text "Use username & password" && tap_label "Use username & password" auth
  local xy
  dump_ui; xy=$(find_xy "Username")
  [ -z "$xy" ] && { bad "login Username field missing"; shot login-fail; return 1; }
  adb shell input tap $xy; sleep 1; type_text "$THEMIS_TEST_USER"
  dump_ui; xy=$(find_xy "Password")
  [ -z "$xy" ] && { bad "login Password field missing"; shot login-fail; return 1; }
  adb shell input tap $xy; sleep 1; type_text "$THEMIS_TEST_PASSWORD"
  adb shell input keyevent BACK; sleep 1   # close keyboard
  dump_ui; xy=$(find_xy "Sign in" 0.4)    # submit, not the tab
  [ -z "$xy" ] && { bad "login submit missing"; shot login-fail; return 1; }
  adb shell input tap $xy
  local i
  for i in $(seq 1 12); do
    sleep 3; dump_ui
    if has_text "Home" && has_text "Library"; then
      ok "login -> home tabs visible (~$((i*3))s)"; shot_new home-after-login; return 0
    fi
    # onboarding gates
    has_text "Skip for now" && tap_label "Skip for now" onboarding
    has_text "Pick your artists" && log "onboarding artist picker shown"
    ui_texts | grep -qiE 'wrong|invalid|failed|error' && {
      bad "login error text: $(ui_texts | grep -iE 'wrong|invalid|failed|error' | head -1)"
      shot login-fail; return 1; }
  done
  bad "login did not reach home in 36s"; shot login-fail; dump_ui login-fail
  health login; return 1
}

# reset_to_tab <Tab>: BACK out of sheets/stacks, tap bottom tab.
# Keyboard eats the first BACK; share sheet eats one too. Cap 5.
reset_to_tab(){
  local tab=$1 i xy
  for i in 1 2 3 4 5; do
    dump_ui; xy=$(find_xy "$tab" 0.82)
    [ -n "$xy" ] && { adb shell input tap $xy; sleep 2; settle 8; dump_ui; return 0; }
    back
  done
  # last resort: relaunch (session persists; lands on Home)
  adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
  sleep 5; settle 8; dump_ui
  xy=$(find_xy "$tab" 0.82)
  [ -n "$xy" ] && { adb shell input tap $xy; sleep 2; settle 8; dump_ui; return 0; }
  bad "could not reset to tab $tab"; return 1
}

# ---------- 2. scripted journey ----------
journey_tabs(){
  local tab s
  for tab in Home Discover Search Library; do
    over_budget && { log "CRAWL budget hit in tabs"; return; }
    reset_to_tab "$tab" || continue
    shot_new "tab-$(echo "$tab" | tr 'A-Z' 'a-z')"
    ok "tab $tab reached"
    for s in 1 2 3; do
      scroll_down; shot_new "tab-$tab-scroll$s"
      health "tab-$tab-scroll$s" || break
    done
    reset_to_tab "$tab"
  done
}

journey_search_play(){
  reset_to_tab Search || return 1
  local xy hit
  dump_ui
  hit=$(find_re 'Songs, artists|Search songs|Search artists')
  if [ -n "$hit" ]; then xy=$(echo "$hit" | cut -d' ' -f1,2)
  else xy=$(python3 "$OUT/uiparse.py" nodes "$OUT/ui-cur.xml" \
        | awk -F'\t' '$4 ~ /EditText/ {print $2, $3; exit}'); fi
  [ -z "$xy" ] && { bad "search field missing"; shot search-fail; return 1; }
  adb shell input tap $xy; sleep 1; type_text "$QUERY"
  adb shell input keyevent KEYCODE_ENTER
  local i found=""
  for i in $(seq 1 10); do
    sleep 3; dump_ui
    ui_texts | grep -qi "no results" && break
    # a result = safe clickable below the field, not a chip/tab
    found=$(python3 "$OUT/uiparse.py" nodes "$OUT/ui-cur.xml" \
      | awk -F'\t' '$3>500 && $3<1950 && $1!="" {print; exit}')
    [ -n "$found" ] && break
  done
  shot_new search-results
  if [ -z "$found" ]; then bad "search '$QUERY' no tappable result in 30s"; back; return 1; fi
  ok "search '$QUERY' results shown"
  local lab cx cy
  lab=$(echo "$found" | cut -f1); cx=$(echo "$found" | cut -f2); cy=$(echo "$found" | cut -f3)
  adb shell input keyevent BACK; sleep 1   # keyboard down, results stay
  dump_ui
  tap_xy "$cx" "$cy" search "result:$lab"
  sleep 5; dump_ui; shot_new after-result-tap
  # playing? miniplayer/player exposes Pause (buttonSemantics label)
  if has_text "Pause"; then ok "playback started (Pause visible)"
  else log "WARN no Pause after result tap — stream may have failed on CI IP"; fi
  health search-play
}

journey_player(){
  # open full player from miniplayer ("Now playing" text) if needed
  dump_ui
  if ! has_text "Queue"; then
    local hit; hit=$(find_re 'Now playing')
    [ -n "$hit" ] && tap_xy $(echo "$hit" | cut -d' ' -f1,2) miniplayer "open-full-player"
    sleep 3; dump_ui
  fi
  shot_new full-player
  has_text "Queue" && ok "full player open (Queue visible)" \
    || { bad "full player not open"; return 1; }
  # pause/play toggle: label must flip
  if has_text "Pause"; then
    tap_label "Pause" player; dump_ui
    has_text "Play" && ok "pause flips to Play" || bad "pause did not flip to Play"
    tap_label "Play" player; sleep 3; dump_ui
    has_text "Pause" && ok "play flips back to Pause" \
      || log "WARN play did not flip back (stream stall?)"
  else
    tap_label "Play" player; sleep 4; dump_ui
    has_text "Pause" && ok "play from player" || log "WARN no Pause after Play"
  fi
  tap_label "Next" player; sleep 4; dump_ui; shot_new player-next
  health player-next && ok "next survived"
  tap_label "Previous" player; sleep 3; dump_ui; health player-prev
  tap_label "Queue" player; sleep 2; dump_ui; shot_new queue
  scroll_down; shot_new queue-scroll; back; dump_ui
  tap_label "Lyrics" player; sleep 3; dump_ui; shot_new lyrics
  scroll_down; back; dump_ui
  # share: More -> Share -> system sheet -> BACK (never tap a target)
  dump_ui
  if has_text "Share"; then tap_label "Share" player
  elif has_text "More"; then
    tap_label "More" player; dump_ui; shot_new player-more
    has_text "Share" && tap_label "Share" player-more
  fi
  sleep 3; dump_ui; shot_new share-sheet; health share
  back; dump_ui
  # close player
  has_text "Close" && tap_label "Close" player || back
  reset_to_tab Home
}

journey_social_library_settings(){
  # Circle + Blend from Home (chips All/Music/Blend/Circle, cards)
  reset_to_tab Home
  dump_ui
  if has_text "Circle"; then
    tap_label "Circle" home; sleep 3; dump_ui; shot_new circle
    scroll_down; shot_new circle-scroll; health circle
    reset_to_tab Home
  else bad "Circle entry missing on Home"; fi
  dump_ui
  if has_text "Blend"; then
    tap_label "Blend" home; sleep 3; dump_ui; shot_new blend
    scroll_down; shot_new blend-scroll; health blend
    reset_to_tab Home
  else log "WARN Blend entry not on Home surface (shelf may be below fold)"; fi
  # Library sections
  reset_to_tab Library; dump_ui; shot_new library
  has_text "Liked" && { tap_label "Liked" library; sleep 2; dump_ui; shot_new library-liked; scroll_down; }
  reset_to_tab Library; dump_ui
  has_text "Downloads" && { tap_label "Downloads" library; sleep 2; dump_ui; shot_new library-downloads; }
  reset_to_tab Home
  # Profile/settings: avatar has only testTag home_avatar, and
  # testTagsAsResourceId is NOT set, so uiautomator cannot see it.
  # Coordinate fallback: top-left avatar (~90,190 at 1080x2400),
  # verified by "Settings" appearing; soft-fail if layout moved.
  dump_ui
  adb shell input tap 90 190; sleep 3; dump_ui; shot_new profile-drawer
  if has_text "Settings"; then
    ok "profile drawer open (avatar coordinate tap)"
    tap_label "Settings" drawer; sleep 3; dump_ui; shot_new settings
    scroll_down; shot_new settings-scroll; scroll_down; shot_new settings-scroll2
    health settings
  else
    bad "profile drawer did not open via avatar tap (layout moved?)"
  fi
  reset_to_tab Home
}

# ---------- 3. BFS crawl ----------
# crawl_screen <tab> <depth>: tap every safe clickable on the current
# screen (snapshot list first — coordinates go stale after navigation,
# so each tap is followed by BACK + reset_to_tab, and the label is
# re-found before tapping when depth==0 list is replayed).
crawl_screen(){
  local tab=$1 depth=$2 screen="$tab-d$depth"
  over_budget && return
  [ "$TAPS" -ge "$MAX_TAPS" ] && return
  dump_ui; shot_new "$screen"
  local list; list=$(python3 "$OUT/uiparse.py" nodes "$OUT/ui-cur.xml" \
    | awk -F'\t' '$1!=""' | head -n 60)
  local tried=0 lab cx cy cls scr xy sig0
  while IFS=$'\t' read -r lab cx cy cls scr; do
    over_budget && { log "CRAWL budget hit ($BUDGET s)"; return; }
    [ "$TAPS" -ge "$MAX_TAPS" ] && { log "CRAWL tap cap $MAX_TAPS hit"; return; }
    [ "$tried" -ge "$PER_SCREEN" ] && break
    # never tap the tab bar itself in BFS (journey covers tabs),
    # never tap miniplayer transport here (journey covers it)
    [ "$cy" -gt 2050 ] && continue
    is_safe "$lab" || { row "$screen" skip "$lab" SKIPPED 0; continue; }
    # re-find label on the CURRENT screen (list may be stale)
    dump_ui; xy=$(find_xy "$lab")
    [ -z "$xy" ] && { row "$screen" tap "$lab" GONE 0; continue; }
    tried=$((tried+1)); TAPS=$((TAPS+1))
    sig0=$(ui_sig)
    tap_xy $xy "$screen" "$lab" || { reset_to_tab "$tab"; continue; }
    dump_ui
    if [ "$(ui_sig)" != "$sig0" ] && [ "$depth" -lt "$MAX_DEPTH" ]; then
      scroll_down; shot_new "$screen-sub-scroll"
      crawl_screen "$tab" $((depth+1))
    fi
    reset_to_tab "$tab"
    # if depth>0 we have lost the parent screen; caller re-enters via
    # its own reset — acceptable: BFS breadth at depth0 is the value.
    [ "$depth" -gt 0 ] && return
  done <<EOF
$list
EOF
}

crawl_all(){
  local tab
  for tab in Home Discover Search Library; do
    over_budget && break
    reset_to_tab "$tab" || continue
    log "CRAWL BFS tab=$tab elapsed=$(elapsed)s taps=$TAPS"
    crawl_screen "$tab" 0
  done
}

# ---------- main (called by parent script) ----------
crawl_main(){
  log "CRAWL_START budget=${BUDGET}s max_taps=$MAX_TAPS depth=$MAX_DEPTH query=$QUERY"
  FATAL_SEEN=$(adb logcat -d 2>/dev/null | grep -c "FATAL EXCEPTION")
  if login; then
    journey_tabs
    journey_search_play && journey_player
    journey_social_library_settings
    crawl_all
  else
    log "CRAWL journey+BFS skipped (no login) — auth screens only"
    shot_new auth-only
  fi
  reset_to_tab Home
  local p f n s
  p=$(awk -F'\t' '$5=="PASS"' "$TSV" | wc -l)
  f=$(awk -F'\t' '$5=="FAIL"||$5=="MISSING"' "$TSV" | wc -l)
  n=$(awk -F'\t' '$5=="NOOP"' "$TSV" | wc -l)
  s=$(awk -F'\t' '$5=="SKIPPED"' "$TSV" | wc -l)
  log "CRAWL_COUNT taps_pass=$p taps_fail=$f taps_noop=$n skipped_unsafe=$s bfs_taps=$TAPS screens_shot=$SHOTS_CRAWL elapsed=$(elapsed)s"
  log "CRAWL_DONE (detail: crawl.tsv, ui-*.xml, shots/crawl-*.png in carrier)"
}

# Run when sourced with CRAWL_AUTORUN=1 (parent sets it), or executed
# directly for a local dry check of the parser helpers.
if [ "${CRAWL_AUTORUN:-0}" = 1 ]; then crawl_main; fi
