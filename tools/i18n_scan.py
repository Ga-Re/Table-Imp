#!/usr/bin/env python3
"""i18n check for module folders.  usage: tools/i18n_scan.py <folder> [<folder>...]
(a) keys used in tr("…") / I18n.t("…") / I18n.tf("…") that are missing in <folder>/i18n_de.gd
    (a key may also live in ANY other module's catalog — all catalogs are merged at runtime)
(b) string literals that still look German (umlauts / typical words) outside i18n_de.gd
Exit code 1 if anything is reported."""
import re, sys, os, glob
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STR = r'"((?:[^"\\]|\\.)*)"'
USE = re.compile(r'(?:\btr|I18n\.tf?|\bT)\(\s*' + STR)
ENTRY = re.compile(r'^\s*' + STR + r'\s*:\s*' + STR, re.M)
GERMAN = re.compile(r'[äöüÄÖÜß]|\b(?:und|oder|nicht|kein|keine|wird|werden|wurde|löschen|speichern|hinzufügen|Karte|Karten|Szene|Kampagne|Notiz|Datei|Ordner|Fehler|wählen|öffnen|schließen|Spieler|Charakter|Einstellungen|Abbrechen|Neu|Neue|Neuer|Neues|Name|Größe|Farbe|Suchen|Bild|alle|Alle|auf|mit|für|von|zum|zur|ist|sind|ein|eine|der|die|das)\b')
catalog = {}
# every module catalog, also nested ones such as sheets/model/i18n_de.gd (hidden folders like .godot are skipped)
for f in glob.glob(os.path.join(ROOT, "**", "i18n_de.gd"), recursive=True):
    for m in ENTRY.finditer(open(f, encoding="utf-8").read()):
        catalog[m.group(1)] = m.group(2)
bad = 0
for folder in sys.argv[1:]:
    folder = folder.rstrip("/")
    missing, german = {}, []
    for dp, _, fns in os.walk(os.path.join(ROOT, folder)):
        for fn in fns:
            if not fn.endswith(".gd") or fn.startswith("i18n_"):
                continue
            p = os.path.join(dp, fn)
            rel = os.path.relpath(p, ROOT)
            for ln, line in enumerate(open(p, encoding="utf-8"), 1):
                code = line.split("#")[0] if '"' not in line.split("#")[0][-1:] else line
                if line.lstrip().startswith("#"):
                    continue
                for m in USE.finditer(line):
                    if m.group(1) not in catalog:
                        missing.setdefault(m.group(1), f"{rel}:{ln}")
                if "i18n-ok" in line:
                    continue
                for m in re.finditer(STR, line):
                    s = m.group(1)
                    if s in catalog or len(s) < 3 or s.startswith(("res://", "user://", "http")):
                        continue
                    if GERMAN.search(s) and not re.fullmatch(r'[\w./:#%-]+', s):
                        german.append(f"{rel}:{ln}: {s[:90]}")
    print(f"== {folder}: {len(missing)} keys without German translation, {len(german)} German-looking literals")
    for k, where in list(missing.items())[:400]:
        print(f"  MISSING  {where}: {k[:100]}")
    for g in german[:400]:
        print(f"  GERMAN   {g}")
    bad += len(missing) + len(german)
sys.exit(1 if bad else 0)
