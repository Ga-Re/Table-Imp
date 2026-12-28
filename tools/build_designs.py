#!/usr/bin/env python3
"""Writes the built-in designs as folders: assets/designs/<id>/design.json and one SVG picture per part (format: assets/designs/README.md).

    python3 tools/build_designs.py [--force] [--out <folder>]

Files of a design that were changed or added by hand stay as they are (tools/made_files.py); --force overwrites the changed ones.
The drawings are in tools/designs/<id>.py, shared helpers in tools/designs/draw.py. There {name} stands for a colour; the written
pictures hold real colours, and "palette" in the design.json says which colour is which name – so they can be opened in any
drawing program and still follow hover, disabled and accent colours in the app.
"""
import importlib
import json
import os
import re
import sys

sys.dont_write_bytecode = True
from designs.versions import VERSIONS
from made_files import MadeFiles

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(os.path.dirname(HERE), "assets", "designs")
DESIGNS = ["standard", "dwarf", "elf", "arcane", "gnome", "parchment", "scifi", "grove", "infernal", "nautical", "celestial", "crypt", "minimal", "cyberpunk"]
FONTS = os.path.join(HERE, "designs", "fonts")      # tools/fetch_fonts.py
ORDER = ["card", "card.light", "plate", "tile", "cell", "outline", "inset", "popup", "badge", "sidebar", "window", "window_mid", "button", "primary", "danger", "input", "nav", "tool", "chip", "tab"]
KEEP = '[remap]\n\nimporter="keep"\n'          # Godot exports the picture as it is instead of turning it into a texture


def rgb(h):
    return [int(h[i:i + 2], 16) / 255 for i in (1, 3, 5)]


def mix(c, to, a):
    return [x + (to - x) * a for x in c]


def colour(name, d):
    """The same rules as AppDesign.color()."""
    base = name.rstrip("+-")
    table = {**d["colors"], **d["inks"]}
    c = mix(rgb(table["accent"]), 1, 0.3) if base == "bar_hi" else rgb(table["accent" if base == "bar" else base])
    if name.endswith("+"):
        c = mix(c, 1, 0.12)
    elif name.endswith("--"):
        c = mix(c, 0, 0.6)
    elif name.endswith("-"):
        c = mix(c, 0, 0.3)
    return "#" + "".join(f"{min(255, max(0, round(x * 255))):02x}" for x in c)


def keep(made, rel):
    with open(made.path(rel) + ".import", "w", encoding="utf-8") as fh:
        fh.write(KEEP)


def write(d, made):
    here = d["id"] + "/"
    palette, taken = {}, {}

    def put(m):
        name = m.group(1)
        if name not in palette:
            h = colour(name, d)
            while h in taken:                  # every name needs a colour of its own: one step more or less blue
                b = int(h[5:], 16)
                h = h[:5] + f"{b - 1 if b > 127 else b + 1:02x}"
            palette[name], taken[h] = h, name
        return palette[name]

    font = d.pop("font", None)                  # (family folder, file[, name in the design]): a heading font with its licence (SIL OFL)
    if font:
        fam, src = font[0], font[1]
        file = font[2] if len(font) > 2 else src
        for name, to in ((src, file), ("OFL.txt", fam + "-OFL.txt")):
            with open(os.path.join(FONTS, fam, name), "rb") as fh:
                made.write(here + to, fh.read())
        keep(made, here + file)
        d.setdefault("heading", {})["file"] = file
    d["parts"] = dict(sorted(d["parts"].items(), key=lambda x: ORDER.index(x[0]) if x[0] in ORDER else 99))
    for name, p in d["parts"].items():
        w, h = p["size"]
        body = re.sub(r"\{([a-z_0-9]+[+-]*)\}", put, p.pop("svg"))
        body = re.sub(r"(<(?:path|g|defs)\b)", r"\n  \1", body)
        p_new = {"image": name + ".svg", **p}
        p.clear()
        p.update(p_new)
        made.write(here + name + ".svg", f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">{body}\n</svg>\n')
        keep(made, here + name + ".svg")
    parts = d.pop("parts")
    d.update(VERSIONS.get(d["id"], {}))         # "light" / "dark": the colours of the other version
    d["palette"] = {h: name for h, name in sorted(taken.items(), key=lambda x: x[1])}
    d["parts"] = parts
    # one part per line: easy to read and to change by hand
    head = json.dumps({k: v for k, v in d.items() if k != "parts"}, ensure_ascii=False, indent=1)[:-2]
    lines = ",\n".join(f'  {json.dumps(k)}: {json.dumps(v, ensure_ascii=False)}' for k, v in parts.items())
    made.write(here + "design.json", head + ',\n "parts": {\n' + lines + "\n }\n}\n")
    made.tidy(here)
    print(made.path(d["id"]), len(parts), "pictures,", len(taken), "colours")


if __name__ == "__main__":
    sys.path.insert(0, HERE)
    made = MadeFiles(sys.argv[sys.argv.index("--out") + 1] if "--out" in sys.argv else OUT, "--force" in sys.argv)
    for name in DESIGNS:
        write(importlib.import_module("designs." + name).design(), made)
    made.save()
