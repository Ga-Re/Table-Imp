#!/usr/bin/env python3
"""Fetches the heading fonts of the designs (SIL Open Font License) from the Google Fonts repository into
tools/designs/fonts/<family>/ together with their licence (OFL.txt). tools/build_designs.py copies them into the design
folders; the design packages carry them with their licence.

    python3 tools/fetch_fonts.py [--force]           (only what is missing; --force fetches all again and overwrites)
"""
import os
import sys
import urllib.parse
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "designs", "fonts")
RAW = "https://raw.githubusercontent.com/google/fonts/main/ofl/{family}/{file}"
UA = "TableImp-build (+https://github.com/Ga-Re/Table-Imp)"
# family folder in google/fonts -> font files
FONTS = {
    "imfellenglishsc": ["IMFeENsc28P.ttf"],
    "rajdhani": ["Rajdhani-SemiBold.ttf"],
    "almendra": ["Almendra-Bold.ttf"],
    "pirataone": ["PirataOne-Regular.ttf"],
    "alegreyasc": ["AlegreyaSC-Bold.ttf"],
    "cinzel": ["Cinzel[wght].ttf"],
    "metamorphous": ["Metamorphous-Regular.ttf"],
    "inter": ["Inter[opsz,wght].ttf"],
    "orbitron": ["Orbitron[wght].ttf"],
}


def fetch(family, name):
    path = os.path.join(OUT, family, name)
    if os.path.exists(path) and "--force" not in sys.argv:
        return
    os.makedirs(os.path.dirname(path), exist_ok=True)
    req = urllib.request.Request(RAW.format(family=family, file=urllib.parse.quote(name)), headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=60) as r, open(path, "wb") as fh:
        fh.write(r.read())
    print("fetched", family, name)


if __name__ == "__main__":
    for fam, files in FONTS.items():
        for f in files + ["OFL.txt"]:
            try:
                fetch(fam, f)
            except Exception as e:  # noqa: BLE001 – report and go on
                print("FAILED", fam, f, e, file=sys.stderr)
