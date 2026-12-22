#!/usr/bin/env python3
"""Generate KubaiIcons.kt from Kubai line icon data (style A: outline).

Source: ~/workspace/custom-skills/kubai-icons/icons-line/<name>.json
(Kubai Icons, copyright Kubai087; example icons may be used in products,
see that repo's LICENSE). Each icon's stroke-2.0 outline layers ("w.2.o",
the geometry packages/core/src/line.js lineMarkup draws for the outline
variant at stroke 2) are copied exactly: every SVG path command becomes
the identical Compose PathData DSL call, no coordinates altered.

Simplifications vs the web renderer, both forced by ImageVector (no masks):
- ghost layers (hover-only) are skipped, same as lineStill().
- gap/occ mask bands (shuffle crossing, library slanted book) are not
  cut out; the strokes simply intersect.
Solid layers (dots) are filled; everything else is a round-cap/join
stroke at the icon's stroke width. Nav "Bold" variants use Kubai's
stroke-2.5 geometry for the selected tab state. HeartFilled uses the
fill-variant treatment (fill + stroke) for the liked state.

Usage: gen_kubai_icons.py [icons-line-dir] [out.kt]
"""
import json
import os
import re
import sys

# kubai name -> Kotlin property
ICONS = [
    ("play", "Play"), ("pause", "Pause"), ("skip-back", "SkipBack"),
    ("skip-forward", "SkipForward"), ("shuffle", "Shuffle"),
    ("repeat", "Repeat"), ("repeat-1", "RepeatOne"), ("heart", "Heart"),
    ("share", "Share"), ("share-2", "Share2"),
    ("more-horizontal", "MoreHorizontal"), ("more-vertical", "MoreVertical"),
    ("playlist", "Playlist"), ("align-left", "Lyrics"), ("download", "Download"),
    ("list", "List"), ("radio", "Radio"), ("user-plus", "UserPlus"),
    ("bell", "Bell"), ("chevron-left", "ChevronLeft"),
    ("chevron-down", "ChevronDown"), ("music", "Music"), ("disc", "Disc"),
    ("home", "Home"), ("compass", "Compass"), ("search", "Search"),
    ("library", "Library"), ("inbox", "Inbox"), ("user-round", "UserRound"),
    ("flame", "Flame"), ("trending-up", "TrendingUp"),
    ("message-circle", "MessageCircle"), ("settings", "Settings"),
    ("plus", "Plus"), ("check", "Check"), ("x", "X"),
    ("arrow-up", "ArrowUp"), ("circle-plus", "CirclePlus"),
    ("list-plus", "ListPlus"), ("pencil", "Pencil"),
]
# Selected-tab variants at Kubai stroke 2.5 geometry.
BOLD = ["home", "compass", "search", "library", "inbox", "user-round"]

TOKEN = re.compile(r"([MLHVC AZ])|(-?\d*\.?\d+(?:e-?\d+)?)")


def fnum(s):
    v = float(s)
    return f"{v:g}f"


def path_dsl(d):
    """SVG path (absolute M L H V C A Z only in this set) -> Kotlin DSL lines."""
    toks = [t for t in re.findall(r"[MLHVC AZ]|-?\d*\.?\d+", d) if t.strip()]
    out, i, cmd = [], 0, None
    arity = {"M": 2, "L": 2, "H": 1, "V": 1, "C": 6, "A": 7}
    while i < len(toks):
        if toks[i].isalpha():
            cmd = toks[i]
            i += 1
            if cmd == "Z":
                out.append("close()")
                continue
        n = arity[cmd]
        a = toks[i:i + n]
        assert len(a) == n, (d, cmd, a)
        i += n
        if cmd == "M":
            out.append(f"moveTo({fnum(a[0])}, {fnum(a[1])})")
            cmd = "L"  # subsequent pairs are implicit lineto
        elif cmd == "L":
            out.append(f"lineTo({fnum(a[0])}, {fnum(a[1])})")
        elif cmd == "H":
            out.append(f"horizontalLineTo({fnum(a[0])})")
        elif cmd == "V":
            out.append(f"verticalLineTo({fnum(a[0])})")
        elif cmd == "C":
            out.append("curveTo(%s)" % ", ".join(fnum(x) for x in a))
        elif cmd == "A":
            large = "true" if float(a[3]) else "false"
            sweep = "true" if float(a[4]) else "false"
            out.append(
                f"arcTo({fnum(a[0])}, {fnum(a[1])}, {fnum(a[2])}, "
                f"{large}, {sweep}, {fnum(a[5])}, {fnum(a[6])})")
    return out


def icon_kotlin(src, name, prop, weight, filled=False):
    data = json.load(open(os.path.join(src, name + ".json")))
    layers = [l for l in data["w"][weight]["o"] if not l.get("ghost")]
    lines = [f"    val {prop}: ImageVector by lazy {{",
             f'        kubai("kubai-{name}", {weight}f, '
             f'{"true" if filled else "false"},']
    for l in layers:
        solid = "true" if l["k"] == "solid" else "false"
        lines.append(f"            {solid} to {{")
        lines += [f"                {c}" for c in path_dsl(l["d"])]
        lines.append("            },")
    lines.append("        )")
    lines.append("    }")
    return lines


def main():
    src = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser(
        "~/workspace/custom-skills/kubai-icons/icons-line")
    out_path = sys.argv[2] if len(sys.argv) > 2 else os.path.join(
        os.path.dirname(__file__), "..", "app", "src", "main", "java",
        "app", "themis", "player", "KubaiIcons.kt")
    body = []
    for name, prop in ICONS:
        body += icon_kotlin(src, name, prop, "2")
        if name == "heart":
            body += icon_kotlin(src, name, "HeartFilled", "2", filled=True)
        if name in ("play", "pause", "skip-back", "skip-forward"):
            # Filled transport glyphs (0.5.13): same Kubai paths,
            # fill-variant treatment like HeartFilled.
            body += icon_kotlin(src, name, prop + "Filled", "2",
                                filled=True)
        if name in BOLD:
            body += icon_kotlin(src, name, prop + "Bold", "2.5")
    header = '''package app.themis.player

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathBuilder
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.unit.dp

/**
 * Kubai line icons (style A: outline, stroke 2 on a 24 grid, white on
 * black via Icon tint) -- Excel's pick over Material icons, which read
 * as Material You. GENERATED by android-native/tools/gen_kubai_icons.py
 * from Kubai's icons-line data (copyright Kubai087; example icons may
 * be used in products, not redistributed as an icon set). Path data is
 * copied exactly from the source; do not hand-edit, regenerate instead.
 *
 * ImageVector has no masks, so Kubai's gap/occ cut-outs (shuffle
 * crossing, library slanted book) render as plain intersecting
 * strokes, and hover-only ghost layers are omitted. Solid layers
 * (dots) are filled, the rest stroked round-cap/join. *Bold variants
 * are Kubai's stroke-2.5 geometry, used for the selected nav tab.
 * Paths are black; Icon(tint = ...) recolours them.
 */
private fun kubai(
    name: String,
    strokeWidth: Float,
    filled: Boolean,
    vararg paths: Pair<Boolean, PathBuilder.() -> Unit>,
): ImageVector {
    val builder = ImageVector.Builder(
        name = name,
        defaultWidth = 24.dp,
        defaultHeight = 24.dp,
        viewportWidth = 24f,
        viewportHeight = 24f,
    )
    for ((solid, segments) in paths) {
        builder.path(
            pathBuilder = segments,
            fill = if (solid || filled) SolidColor(Color.Black) else null,
            stroke = if (solid && !filled) null else SolidColor(Color.Black),
            strokeLineWidth = strokeWidth,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
        )
    }
    return builder.build()
}

object KubaiIcons {
'''
    with open(out_path, "w") as fh:
        fh.write(header + "\n".join(body) + "\n}\n")
    print(f"wrote {out_path}: {len(ICONS)} icons + heart-filled + "
          f"{len(BOLD)} bold nav variants")


if __name__ == "__main__":
    main()
