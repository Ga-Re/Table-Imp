#!/usr/bin/env python3
"""Makes the Phosphor icon sets (MIT licence, https://phosphoricons.com) for the app's built-in icon names:
tools/icons/phosphor-<weight>.json = {id, name, author, license, source, version, style, icons: {built-in name: SVG}}.
tools/build_app_packs.gd turns them into icon packages (official-packages/icons-phosphor-<weight>.timp).

    python3 tools/fetch_phosphor.py [--force]        (a set that was changed by hand stays; --force overwrites it)

Reads the icons from the published npm package @phosphor-icons/core (one download). The SVGs are made 24 px wide and
white (#ffffff), like the built-in ones, so the app can colour them.
"""
import io
import json
import os
import re
import sys
import tarfile
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "icons"))
sys.dont_write_bytecode = True
from made_files import MadeFiles  # noqa: E402
from phosphor_map import MAP  # noqa: E402

ROOT = os.path.dirname(HERE)
OUT = os.path.join(HERE, "icons")
UA = "TableImp-build (+https://github.com/Ga-Re/Table-Imp)"
META = "https://registry.npmjs.org/@phosphor-icons/core/latest"
WEIGHTS = {
    "thin": ({"en": "Phosphor Thin", "de": "Phosphor dünn"}, {"stroke": 1.1}),
    "light": ({"en": "Phosphor Light", "de": "Phosphor leicht"}, {"stroke": 1.5}),
    "regular": ({"en": "Phosphor", "de": "Phosphor"}, {"stroke": 2}),
    "bold": ({"en": "Phosphor Bold", "de": "Phosphor kräftig"}, {"stroke": 2.6}),
    "fill": ({"en": "Phosphor Filled", "de": "Phosphor gefüllt"}, {"stroke": 2.4}),
    "duotone": ({"en": "Phosphor Duotone", "de": "Phosphor zweifarbig"}, {"stroke": 2, "glow": 0.25}),
}


def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": UA}), timeout=120) as r:
        return r.read()


def lucide_names():
    folder = os.path.join(ROOT, "assets", "icons")
    return sorted(f[:-4] for f in os.listdir(folder) if f.endswith(".svg") and not f.startswith("."))


def white(svg):
    """24 px, white, nothing but the drawing."""
    svg = svg.replace("currentColor", "#ffffff")
    svg = re.sub(r"<svg[^>]*>", '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 256 256" fill="#ffffff">', svg, count=1)
    return re.sub(r"\s+", " ", svg).strip()


def main():
    meta = json.loads(get(META))
    version = meta["version"]
    tar = tarfile.open(fileobj=io.BytesIO(get(meta["dist"]["tarball"])), mode="r:gz")
    files = {m.name: m for m in tar.getmembers() if m.isfile() and m.name.endswith(".svg")}
    lic = tar.extractfile("package/LICENSE").read().decode("utf-8") if "package/LICENSE" in [m.name for m in tar.getmembers()] else ""
    names = lucide_names()
    made = MadeFiles(OUT, "--force" in sys.argv)
    for w, (title, style) in WEIGHTS.items():
        icons = {}
        for n in names:
            ph = MAP.get(n, n)
            path = f"package/assets/{w}/{ph}{'' if w == 'regular' else '-' + w}.svg"
            if path in files:
                icons[n] = white(tar.extractfile(files[path]).read().decode("utf-8"))
        doc = {"id": "phosphor-" + w, "name": title, "author": "Phosphor Icons (Helena Zhang, Tobias Fried)", "license": "MIT",
               "source": "https://phosphoricons.com", "version": version, "attribution": "Phosphor Icons, MIT License",
               "license_text": lic, "style": style, "icons": icons}
        made.write(f"phosphor-{w}.json", json.dumps(doc, ensure_ascii=False, indent=0))
        print(w, len(icons), "of", len(names))
    made.save()


if __name__ == "__main__":
    main()
