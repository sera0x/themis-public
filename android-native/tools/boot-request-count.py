#!/usr/bin/env python3
"""Static boot-request inventory for Android cold start (signed-in).

Counts API requests fired on cold boot, split by when they fire:
  critical  - no intentional delay; compete with first Home paint
  deferred  - intentionally delayed behind first paint
Duplicates that Api.get() collapses in flight count once in totals.

This is a source-level model, not a network capture: it reads the
boot call sites and checks for the defer/dedupe guards, so removing
a guard makes the count go back up. Assumptions: signed in, no
queued downloads, Firebase unconfigured (push register is a no-op),
Parity198 rows absent from Home shelves. Parity198 fallbacks fire
only when the primary row is empty, so typical/worst are both shown.

Usage: boot-request-count.py [repo-root]   (default: script's repo)
"""
import re
import sys
from pathlib import Path

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[2]
src = root / "android-native/app/src/main/java/app/themis/player"


def read(name):
    p = src / name
    return p.read_text() if p.exists() else ""


main = read("MainActivity.kt")
api = read("Api.kt")
notif = read("Notifications.kt")
bundle = read("Bundle198.kt")
circle = read("CircleBlend.kt")
update = read("UpdateCheck.kt")

# --- feature guards -------------------------------------------------
token_first = "cached_me" in main            # identity seeded from disk
media_token_at_boot = bool(re.search(r"fun init\(context: Context\) \{[^}]*prefetchMediaToken\(\)", api, re.S))
update_deferred = "delay(8_000)" in update or "delay(8000)" in update
get_dedupe = "inflightGets" in api           # concurrent identical GETs share one call
centre_prefetched = "prefetchedUnread" in notif
resume_skips_boot = "resumeSignal == 1" in main
liked_deferred = "BOOT_DEFER_LIKED_MS" in main
blend_deferred = "BOOT_DEFER_BLEND_MS" in circle
parity_deferred = "BOOT_DEFER_PARITY_MS" in bundle
parity_parallel = "async {" in bundle.split("fun Parity198HomeRows")[1].split("Column {")[0] \
    if "fun Parity198HomeRows" in bundle else False
poll_deferred = "BOOT_DEFER_SOCIAL_MS" in main
charts_sites = main.count("Api.chartsHome()")  # Home load + effect + Settings
home_charts_sites = 2 if "scope.launch {\n            runCatching { Api.chartsHome() }" in main \
    and main.count("runCatching { Api.chartsHome() }") >= 2 else 1

# --- inventory: (label, count_typical, count_worst, wave) -----------
# wave: "critical" | "deferred"
rows = []
rows.append(("GET me (revalidate)" if token_first else "GET me (GATES first paint)", 1, 1, "critical"))
if media_token_at_boot:
    rows.append(("GET audio/token (Api.init prefetch)", 1, 1, "critical"))
rows.append(("GET personal/home", 1, 1, "critical"))
rows.append(("GET social/unread (main poll)", 1, 1, "critical"))
if not resume_skips_boot:
    rows.append(("GET social/unread (boot resume dup)", 1, 1, "critical"))
rows.append(("GET blend list", 1, 1, "deferred" if blend_deferred else "critical"))
rows.append(("GET likes (huge-account payload)", 1, 1, "deferred" if liked_deferred else "critical"))
rows.append(("GET library (follows)", 1, 1, "deferred" if liked_deferred else "critical"))
rows.append(("GET charts/home", home_charts_sites, home_charts_sites,
             "deferred" if "deferCharts" in main else "critical"))
rows.append(("GET social/me (main poll)", 1, 1, "deferred" if poll_deferred else "critical"))
# NotificationCentre.poll internals
if centre_prefetched:
    rows.append(("GET social/recs + note-likes (centre)", 2, 2,
                 "deferred" if poll_deferred else "critical"))
else:
    rows.append(("centre poll: unread+recs+social/me+note-likes (2 dups)", 4, 4, "critical"))
rows.append(("Parity198 rows (radar/daylist/rediscover + fallbacks)", 3, 6,
             "deferred" if parity_deferred else "critical"))
rows.append(("GET static/update.json", 1, 1, "deferred" if update_deferred else "critical"))

# In-flight dedupe collapses concurrent duplicates (unread x3,
# social/me x2, charts x2) even where call sites remain.
dedupe_saves = 0
if get_dedupe:
    dedupe_saves = (0 if resume_skips_boot else 1) \
        + (0 if centre_prefetched else 2) \
        + max(0, home_charts_sites - 1)

crit_t = sum(t for _, t, _, w in rows if w == "critical")
crit_w = sum(w_ for _, _, w_, w in rows if w == "critical")
def_t = sum(t for _, t, _, w in rows if w == "deferred")
def_w = sum(w_ for _, _, w_, w in rows if w == "deferred")

print(f"boot requests  root={root}")
print(f"{'request':<58} {'typ':>4} {'worst':>6}  wave")
for label, t, w_, wave in rows:
    print(f"{label:<58} {t:>4} {w_:>6}  {wave}")
print("-" * 84)
print(f"{'CRITICAL (compete with first paint)':<58} {crit_t:>4} {crit_w:>6}")
print(f"{'deferred behind first paint':<58} {def_t:>4} {def_w:>6}")
print(f"{'total fired at boot':<58} {crit_t + def_t:>4} {crit_w + def_w:>6}")
if dedupe_saves:
    print(f"in-flight GET dedupe collapses {dedupe_saves} of the above duplicates")
print(f"guards: token_first={token_first} get_dedupe={get_dedupe} "
      f"centre_prefetched={centre_prefetched} resume_skip={resume_skips_boot} "
      f"parity_parallel={parity_parallel} charts_call_sites={charts_sites}")
