#!/usr/bin/env python3
"""Before/after MiB for iOS image decode buckets + NSCache byte cap (10WH Win3).

Mirrors ImageStore in native/THEMIS/Artwork.swift and the size mapping in
API.artURL(videoId:size:). The bucket list and byte-cap tiers are parsed
out of Artwork.swift so this script fails if the code drifts from the math.

Model: a decoded bitmap costs width*height*4 bytes. Before: the whole
downloaded frame was decoded and cached (count cap 220, no byte cap, no
NSCache cost). After: ImageIO thumbnail-decodes, bar-trim removes the
letterbox, the image is centre-cropped to the display aspect (the pixels
scaledToFill showed anyway) and resized down to the display bucket, never
upscaled. Content sizes after bar-trim: hqdefault 480x360 -> 480x270,
mqdefault 320x180 (no bars), maxresdefault 1280x720 (no bars).
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ARTWORK = (ROOT / "native/THEMIS/Artwork.swift").read_text()
API = (ROOT / "native/THEMIS/API.swift").read_text()

m = re.search(r"static let buckets = \[([\d, ]+)\]", ARTWORK)
assert m, "bucket list not found in Artwork.swift"
BUCKETS = [int(x) for x in m.group(1).split(",")]
assert "memory.totalCostLimit = Self.byteCap" in ARTWORK
assert "cost: Self.cost(of: image)" in ARTWORK, "NSCache cost must be passed"
caps = sorted({int(x) for x in re.findall(r"\? (\d+) : (\d+)", ARTWORK)[0]})
assert caps == [32, 48], f"byte-cap tiers changed: {caps}"
assert "mqdefault.jpg" in API and "size <= 240" in API

MIB = 1024 * 1024


def mib(w, h):
    return w * h * 4 / MIB


def bucket_for(w_pt, h_pt, scale=3):
    needed = -(-int(max(w_pt, h_pt) * scale) // 1)
    return next((b for b in BUCKETS if b >= needed), BUCKETS[-1])


def after(content_w, content_h, w_pt, h_pt, scale=3):
    """Stored pixels after aspect crop + resize to bucket (never upscale)."""
    aspect = w_pt / h_pt
    crop_w = min(content_w, content_h * aspect)
    crop_h = min(content_h, content_w / aspect)
    bucket = bucket_for(w_pt, h_pt, scale)
    long_side = max(crop_w, crop_h)
    if long_side > bucket:
        f = bucket / long_side
        crop_w, crop_h = crop_w * f, crop_h * f
    return round(crop_w), round(crop_h), bucket


# (label, frame pt, before frame px, after content px)
# Before URL: <=640 hqdefault 480x360; >=640 maxres 1280x720.
# After URL:  <=240 mqdefault 320x180; 241-639 hq; >=640 maxres.
CASES = [
    ("row 44pt (TrackRow)",        (44, 44),   (480, 360),   (320, 180)),
    # AsyncImage bypasses ImageStore: it only gains the mqdefault URL,
    # so its decode is the whole 320x180 frame, no bucket crop.
    ("row 48pt (AsyncImage)",      (48, 48),   (480, 360),   None),
    ("miniplayer 40pt",            (40, 40),   (480, 360),   (320, 180)),
    ("queue 36pt",                 (36, 36),   (480, 360),   (320, 180)),
    ("card 148pt (TrackCard)",     (148, 148), (1280, 720),  (1280, 720)),
    ("genre tile 150x108pt",       (150, 108), (1280, 720),  (1280, 720)),
    ("artist circle 96pt",         (96, 96),   (480, 360),   (480, 270)),
    ("release 220pt",              (220, 220), (1280, 720),  (1280, 720)),
    ("playlist hero 152pt",        (152, 152), (1280, 720),  (1280, 720)),
    ("player hero 340pt",          (340, 340), (1280, 720),  (1280, 720)),
    ("artist banner 390x370pt",    (390, 370), (1280, 720),  (1280, 720)),
    ("row 44pt @2x old phone",     (44, 44),   (480, 360),   (320, 180)),
]

print(f"buckets={BUCKETS}  byteCap tiers MiB={caps}  countLimit=220")
print(f"{'case':28} {'before':>16} {'after':>16} {'bucket':>6} {'cut':>6}")
results = {}
for label, (w_pt, h_pt), (bw, bh), content in CASES:
    scale = 2 if "@2x" in label else 3
    if content is None:
        aw, ah, bucket = 320, 180, 0
    else:
        aw, ah, bucket = after(content[0], content[1], w_pt, h_pt, scale)
    before, now = mib(bw, bh), mib(aw, ah)
    results[label] = (before, now)
    print(f"{label:28} {bw}x{bh} {before:5.2f}MiB {aw}x{ah} {now:5.2f}MiB "
          f"{bucket:6} {100 * (1 - now / before):5.0f}%")

row_before, row_after = results["row 44pt (TrackRow)"]
assert abs(row_before - 0.66) < 0.01, row_before
assert row_after <= 0.09, f"row after {row_after:.3f} MiB, need ~0.07"
assert row_after / row_before < 0.15

print()
print("cache worst case (220 entries, the old count cap):")
print(f"  before: 220 hq rows      = {220 * row_before:6.1f} MiB, no byte cap")
print(f"  after:  220 row buckets  = {220 * row_after:6.1f} MiB")
print(f"  after:  220 card buckets = {220 * results['card 148pt (TrackCard)'][1]:6.1f} MiB"
      f" -> byte cap binds at {caps[0]} MiB (<=3GiB) / {caps[1]} MiB, NSCache evicts by cost")
print(f"  1000 likes scroll: retained rows capped at 220 x {row_after:.3f} = "
      f"{220 * row_after:.1f} MiB; the rest re-decode from the disk copy, no network")
print()
print("unchanged by design: lockscreen/animated poster/share load full-size")
print("(no bucket), disk keeps one full copy per URL, fallback chain order same.")
print("OK")
