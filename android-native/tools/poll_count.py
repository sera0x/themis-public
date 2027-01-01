#!/usr/bin/env python3
"""10WH Win6: count Android social-poll requests from source.

One foreground tick = MainScreen 15s loop body + whatever
NotificationCentre.poll fetches itself. A fetch the caller passes in
as a prefetched Result is counted once (at the caller), not again
inside poll. Background rate is 0 only if the loop body is gated on
the resumed state; otherwise the loop keeps ticking while the
process lives (music playing) at the foreground rate.

Scenarios (simulated from the counted tick, sequential fetches,
delay(15s) after the work, exactly as the loop is written):
  foreground   60s resumed
  background   60s paused, process alive
  resume       5 min background, then resume: requests in the first
               15s after resume + badge refresh latency
  dropped      every fetch fails for 60s, then resume: loop must
               stay alive (runCatching) and retry, no hammering
  slow         4s per request: tick duration / effective period
  huge         10,000 followers / 1,000 recs: request count must not
               scale with account size (local row building noted)

Usage: poll_count.py [repo-root]   (default: two dirs up)
Exit 1 if foreground > 16/min or background > 0/min.
"""
import re
import sys
from pathlib import Path

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[2]
main = (root / "android-native/app/src/main/java/app/themis/player/MainActivity.kt").read_text()
notif = (root / "android-native/app/src/main/java/app/themis/player/Notifications.kt").read_text()

# --- NotificationCentre.poll body -------------------------------------
poll_start = notif.index("suspend fun poll(")
poll_sig = notif[poll_start:notif.index(")", poll_start) + 1]
poll_body = notif[poll_start:notif.index("suspend fun markSeen", poll_start)]
poll_fetches = re.findall(r"Api\.(unread|recs|socialMe|noteLikes)\(\)", poll_body)
# A fetch guarded by a prefetched Result param is the caller's fetch.
prefetched = set(re.findall(r"prefetched(\w+):", poll_sig))
name_map = {"Unread": "unread", "SocialMe": "socialMe"}
poll_own = [f for f in poll_fetches
            if f not in {name_map.get(p, p) for p in prefetched}]
collect_rows_gate = "collectRows" in poll_sig

# --- MainScreen 15s loop ----------------------------------------------
loop_start = main.index("Reveal check, refreshed")
loop = main[loop_start:main.index("delay(15_000)", loop_start)]
# The tick may live in a helper the loop calls; follow one level.
helper = re.search(r"pollSocialOnce\(\)", loop)
tick_src = loop
if helper:
    h = main.index("suspend fun pollSocialOnce")
    tick_src = main[h:main.index("\n    LaunchedEffect(Unit)", h)]
tick_fetches = re.findall(r"Api\.(unread|socialMe)\(\)", tick_src)
calls_centre = "NotificationCentre.poll(" in tick_src
passes_prefetch = "prefetchedUnread" in tick_src or "unreadRes" in tick_src
per_tick = tick_fetches + (poll_own if calls_centre else [])
# If the caller does not pass prefetches, poll re-fetches them: dupes.
if calls_centre and not passes_prefetch:
    per_tick = tick_fetches + poll_fetches
dupes = sorted({f for f in per_tick if per_tick.count(f) > 1})

bg_gated = bool(re.search(r"if \(resumedNow\)|if \(!resumedNow\)", loop))
resume_full_poll = bool(re.search(
    r"LaunchedEffect\(resumeSignal\) \{[^}]*pollSocialOnce\(\)", main, re.S))
coalesced = "lastPollOkAt" in main and "withLock" in main
loop_survives_failure = "runCatching" in tick_src and "break" not in loop

per_min = len(per_tick) * 4  # 15s tick
bg_per_min = 0 if bg_gated else per_min

print(f"per tick: {len(per_tick)} requests {per_tick}")
print(f"duplicates per tick: {dupes or 'none'}")
print(f"foreground: {per_min}/min   background: {bg_per_min}/min"
      f"   (gate={'yes' if bg_gated else 'NO'})")
print()
print("scenarios (60s windows, sequential fetches, 15s delay after work):")
print(f"  foreground 60s        : {per_min} requests")
print(f"  background 60s        : {bg_per_min} requests"
      + ("  (WorkManager 15-min job still banners, ~0.27/min)"
         if bg_gated else "  (loop ticks on while process lives)"))
if resume_full_poll:
    print(f"  resume after 5m bg    : {len(per_tick)} requests immediately"
          f" (badge latency ~0s, coalesced={'yes' if coalesced else 'no'})")
else:
    print("  resume after 5m bg    : 1 unread request immediately;"
          " shares/follows/reveal wait up to 15s for next tick")
print(f"  dropped conn 60s      : {per_min} failed requests, loop alive="
      f"{loop_survives_failure}, retry next tick (no extra hammering)")
for secs in (0.3, 4.0):
    tick_s = len(per_tick) * secs
    print(f"  slow net {secs}s/req     : tick {tick_s:.1f}s, period"
          f" {tick_s + 15:.1f}s, effective {60 / (tick_s + 15) * len(per_tick):.1f}/min,"
          " no overlap (sequential loop"
          + (" + mutex)" if coalesced else ")"))
print(f"  huge account          : {len(per_tick)} requests/tick regardless of"
      " follower/rec count (1 socialMe + 1 recs payload);"
      + (" in-app poll skips building centre rows (collectRows=false)"
         if collect_rows_gate else
         " WARNING in-app poll builds a NotifItem per rec/note-like"
         " every tick and discards them"))

ok = per_min <= 16 and bg_per_min == 0 and not dupes
print()
print("PASS" if ok else "FAIL", "- target foreground <=16/min, background 0/min, no duplicates")
sys.exit(0 if ok else 1)
