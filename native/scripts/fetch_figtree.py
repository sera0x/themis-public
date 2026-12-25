#!/usr/bin/env python3
"""Fetch Figtree (SIL OFL 1.1) from the official Google Fonts repo and
instantiate the three static weights THEMIS uses (400/500/700).

Why this exists: the google/fonts repo ships Figtree only as a variable
font (ofl/figtree/Figtree[wght].ttf), and the GitHub push path used for
this repo is UTF-8 text only, so the TTFs cannot be committed. CI runs
this before xcodegen; the app falls back to the system font if the files
are ever missing, so a failed fetch degrades type, never crashes.

Source: https://github.com/google/fonts/tree/main/ofl/figtree
Licence: SIL Open Font License 1.1 (OFL.txt, copied next to the TTFs).
"""
import hashlib
import io
import pathlib
import sys
import urllib.request

BASE = "https://raw.githubusercontent.com/google/fonts/main/ofl/figtree"
# sha256 of the files as fetched 2026-12-25. If upstream updates the
# font, this fails loudly instead of silently shipping different type;
# re-verify the licence/source, then update these hashes.
EXPECTED = {
    "Figtree%5Bwght%5D.ttf": "26ad3db9b31ff7dde67a91ff515d022d2f495cd506590699cf264f0bfe6fb714",
    "OFL.txt": "140d37233e7f3ce7313798befa9600893bcceaf41a55fa0fa5ad52f7f657a268",
}
WEIGHTS = {400: "Regular", 500: "Medium", 700: "Bold"}
OUT = pathlib.Path(__file__).resolve().parent.parent / "THEMIS"


def fetch(name: str) -> bytes:
    import time
    import urllib.error

    data = None
    for attempt in range(5):
        try:
            with urllib.request.urlopen(f"{BASE}/{name}", timeout=60) as r:
                data = r.read()
            break
        except urllib.error.URLError:
            if attempt == 4:
                raise
            time.sleep(2 * (attempt + 1))
    digest = hashlib.sha256(data).hexdigest()
    if digest != EXPECTED[name]:
        sys.exit(f"sha256 mismatch for {name}: {digest} != {EXPECTED[name]}")
    return data


def rename(font, subfamily: str) -> None:
    """The variable font's default instance is Light; instancing keeps
    those names, so UIFont(name: "Figtree-Regular") would not resolve.
    Rewrite the name table to the real static instance names."""
    ps = f"Figtree-{subfamily}"
    full = "Figtree" if subfamily == "Regular" else f"Figtree {subfamily}"
    values = {
        1: "Figtree" if subfamily in ("Regular", "Bold") else full,
        2: "Bold" if subfamily == "Bold" else "Regular",
        3: f"THEMIS bundle176;{ps}",
        4: full,
        6: ps,
        16: "Figtree",
        17: subfamily,
    }
    name = font["name"]
    for nid, value in values.items():
        name.setName(value, nid, 3, 1, 0x409)  # Windows, Unicode BMP, en-US
        name.setName(value, nid, 1, 0, 0)      # Macintosh, Roman, English
    # Bold style bits so iOS treats Bold as the bold face of the family.
    if subfamily == "Bold":
        font["OS/2"].fsSelection |= 0x20
        font["OS/2"].fsSelection &= ~0x40
        font["head"].macStyle |= 0x01
    else:
        font["OS/2"].fsSelection &= ~0x20
        font["head"].macStyle &= ~0x01


def main() -> None:
    try:
        from fontTools.ttLib import TTFont
        from fontTools.varLib.instancer import instantiateVariableFont
    except ImportError:
        sys.exit("fonttools is required: python3 -m pip install fonttools")

    variable = fetch("Figtree%5Bwght%5D.ttf")
    (OUT / "Figtree-OFL.txt").write_bytes(fetch("OFL.txt"))
    for weight, subfamily in WEIGHTS.items():
        font = TTFont(io.BytesIO(variable))
        instantiateVariableFont(font, {"wght": weight}, inplace=True)
        rename(font, subfamily)
        path = OUT / f"Figtree-{subfamily}.ttf"
        font.save(path)
        print(f"wrote {path} ({path.stat().st_size} bytes, wght={weight})")


if __name__ == "__main__":
    main()
