#!/usr/bin/env python3
"""Generator for the official Table Imp rules packages (format "table-imp-rules", format_version 2).

Run with an isolated interpreter from the repository root (or anywhere):

    python3 -I tools/rules/build_rules.py --edition 2024     # writes official-packages/rules-dnd5e-2024.json
    python3 -I tools/rules/build_rules.py --edition 2014     # needs tools/rules/ed2014.py + curated-2014.json
    python3 -I tools/rules/build_rules.py --edition 2024 --check   # build + validate, write nothing
    python3 -I tools/rules/build_rules.py --edition 2024 --fetch   # refetch the 5e-bits inputs first
    python3 -I tools/rules/build_rules.py --index            # size + sha256 into official-packages/index.json

Framework only: everything edition specific lives in the edition module `tools/rules/ed<edition>.py`
(function `build(ctx) -> dict`, constants `FETCH`, `INDEX_ENTRY`, `OUT_FILE`, optional `MIN_COUNTS`) and its hand-curated
overlay `tools/rules/curated-<edition>.json`. The output is deterministic (sorted keys, compact
separators, UTF-8) so a second run gives identical bytes, and it is validated with the Python port of
RulesSchema (`rules_check.py`) before anything is written: on errors nothing is written.
"""

from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
import re
import sys
import unicodedata
import urllib.request

TOOLS_DIR = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(TOOLS_DIR))
PACK_DIR = os.path.join(ROOT, "official-packages")
INDEX_FILE = os.path.join(PACK_DIR, "index.json")
GERMAN_PACKAGE = os.path.join(PACK_DIR, "compendium-de-srd521-source.json")
FORMAT = "table-imp-rules"
FORMAT_VERSION = 2


# ------------------------------------------------------------------------------------------------
# Module loading (python3 -I does not put this folder on sys.path, so modules load by file path)
# ------------------------------------------------------------------------------------------------

def load_module(name: str, path: str):
	spec = importlib.util.spec_from_file_location(name, path)
	if spec is None or spec.loader is None:
		raise SystemExit("cannot load " + path)
	mod = importlib.util.module_from_spec(spec)
	sys.modules[name] = mod
	spec.loader.exec_module(mod)
	return mod


def rules_check():
	return sys.modules.get("rules_check") or load_module("rules_check", os.path.join(TOOLS_DIR, "rules_check.py"))


# ------------------------------------------------------------------------------------------------
# Small helpers shared by the edition modules (reach them as ctx.fw.<name>)
# ------------------------------------------------------------------------------------------------

def read_json(path: str):
	with open(path, "r", encoding="utf-8") as f:
		return json.load(f)


def slugify(text: str) -> str:
	"""ASCII slug like the 5e-bits / compendium ids: "Dungeoneer's Pack" -> "dungeoneers-pack"."""
	t = unicodedata.normalize("NFKD", str(text)).encode("ascii", "ignore").decode("ascii").lower()
	t = t.replace("'", "").replace("\u2019", "")
	t = re.sub(r"[^a-z0-9]+", "-", t)
	return t.strip("-")


def norm(text: str) -> str:
	"""Lower-case, NFC, single spaces: the key used to compare names."""
	t = unicodedata.normalize("NFC", str(text)).lower().replace("\u2019", "'")
	return re.sub(r"\s+", " ", t).strip()


def name(en: str, de: str = "") -> dict:
	return {"en": str(en), "de": str(de or en)}


def cost_cp(text) -> int:
	"""'5 GM' / '2 SM' / '1 KM' / '1.500 GM' / '15 gp' -> copper pieces; unknown -> 0."""
	if text is None:
		return 0
	if isinstance(text, dict):  # 5e-bits {"quantity": 15, "unit": "gp"}
		return cost_cp("%s %s" % (text.get("quantity", 0), text.get("unit", "gp")))
	m = re.match(r"^\s*([\d.,]+)\s*([A-Za-z]+)", str(text))
	if not m:
		return 0
	num = m.group(1).replace(".", "").replace(",", ".")
	try:
		val = float(num)
	except ValueError:
		return 0
	unit = m.group(2).lower()
	mult = {"km": 1, "cp": 1, "sm": 10, "sp": 10, "em": 50, "ep": 50, "gm": 100, "gp": 100, "pm": 1000, "pp": 1000}.get(unit, 0)
	return int(round(val * mult))


def weight_lb(text):
	"""'2 lb' / '0.5 lb' / None -> number (int when whole)."""
	if text is None:
		return 0
	if isinstance(text, (int, float)):
		return num(text)
	m = re.match(r"^\s*([\d.,]+)", str(text))
	if not m:
		return 0
	try:
		return num(float(m.group(1).replace(",", ".")))
	except ValueError:
		return 0


def range_ft(text):
	"""Spell range text -> feet for the rules data ('120 feet' -> 120, 'Touch' / 'Self …' -> 0, '1 mile' -> 5280);
	None for ranges without a distance (Sight, Special, Unlimited)."""
	t = str(text or "").strip().lower()
	if t.startswith("self") or t.startswith("touch"):
		return 0
	m = re.match(r"^(\d+)\s*(feet|foot|ft)\b", t)
	if m:
		return int(m.group(1))
	m = re.match(r"^(\d+)\s*miles?\b", t)
	if m:
		return int(m.group(1)) * 5280
	return None


def num(v):
	"""Whole floats become ints so the JSON stays compact and stable."""
	if isinstance(v, float) and v.is_integer():
		return int(v)
	return v


def first_sentence(text: str, limit: int = 220) -> str:
	"""First sentence of a rules text (markdown stripped), at most `limit` characters."""
	t = str(text or "").strip()
	t = re.split(r"\s*\n", t)[0]  # first paragraph only (lists and tables follow on their own lines)
	t = re.sub(r"\*+|_+|`", "", t)
	t = re.sub(r"^\([^)]*\)\s*", "", t)  # a leading "(13. Stufe)" marker
	t = re.sub(r"\s+", " ", t).strip()
	if not t:
		return ""
	# a sentence ends at ". " / "! " / "? " that does not follow a short abbreviation (z. B., u. a., ca.)
	for m in re.finditer(r"[.!?](\s|$)", t):
		end = m.start() + 1
		before = t[max(0, end - 5):end]
		if re.search(r"(\b[a-zA-Z]\.|\d\.|\bca\.|\bbzw\.|\bmin\.|\bmax\.|\bggf\.|\bvgl\.|\bNr\.)$", before) and end < len(t):
			continue
		t = t[:end]
		break
	if len(t) > limit:
		t = t[:limit - 1].rsplit(" ", 1)[0].rstrip(",;:") + "\u2026"
	return t


HEADING_RE = re.compile(r"^###\s+(?:Stufe|Level)\s+(\d+):\s*(.+?)\s*$", re.M)


def level_headings(body: str) -> list:
	"""[(level, heading name)] of '### Stufe N: <Name>' headings in a class/subclass body."""
	return [(int(a), b) for a, b in HEADING_RE.findall(body or "")]


def heading_section(body: str, level: int, title: str) -> str:
	"""Text below '### Stufe <level>: <title>' up to the next heading."""
	pat = re.compile(r"^###\s+(?:Stufe|Level)\s+%d:\s*%s\s*$" % (level, re.escape(title)), re.M)
	m = pat.search(body or "")
	if not m:
		return ""
	rest = body[m.end():]
	nxt = re.search(r"^#{1,3}\s", rest, re.M)
	return rest[:nxt.start()] if nxt else rest


def plain_section(body: str, title: str, depth: int = 2) -> str:
	"""Text below a '## <title>' heading up to the next heading of the same or a higher level."""
	pat = re.compile(r"^%s\s+%s\s*$" % ("#" * depth, re.escape(title)), re.M)
	m = pat.search(body or "")
	if not m:
		return ""
	rest = body[m.end():]
	nxt = re.search(r"^#{1,%d}\s" % depth, rest, re.M)
	return rest[:nxt.start()] if nxt else rest


def dump(data) -> bytes:
	"""Canonical compact JSON: sorted keys, no spaces, UTF-8, trailing newline."""
	return (json.dumps(data, sort_keys=True, separators=(",", ":"), ensure_ascii=False) + "\n").encode("utf-8")


def file_digest(path: str):
	with open(path, "rb") as f:
		raw = f.read()
	return len(raw), hashlib.sha256(raw).hexdigest()


# ------------------------------------------------------------------------------------------------
# The German SRD 5.2.1 compendium package (read-only input)
# ------------------------------------------------------------------------------------------------

class GermanPack:
	"""Index over official-packages/compendium-de-srd521-source.json: entries by type and slug / English name."""

	def __init__(self, path: str):
		self.path = path
		raw = read_json(path)
		self.manifest = raw.get("manifest", {})
		self.attribution = str(self.manifest.get("attribution", ""))
		self.by_type: dict = {}
		self.slug: dict = {}
		self.en: dict = {}
		for e in raw.get("entries", []):
			t = str(e.get("type", ""))
			s = str(e.get("id", "")).split(":")[-1]
			self.by_type.setdefault(t, []).append(e)
			self.slug[(t, s)] = e
			if e.get("name_en"):
				self.en.setdefault((t, norm(e["name_en"])), e)

	def entries(self, kind: str) -> list:
		return sorted(self.by_type.get(kind, []), key=lambda e: str(e.get("id")))

	def get(self, kind: str, slug: str):
		return self.slug.get((kind, slug))

	def by_en(self, kind: str, en_name: str):
		return self.en.get((kind, norm(en_name)))

	def de(self, kind: str, slug: str = "", en_name: str = "") -> str:
		e = self.get(kind, slug) if slug else None
		if e is None and en_name:
			e = self.by_en(kind, en_name)
		return str(e.get("name", "")) if e else ""


# ------------------------------------------------------------------------------------------------
# Build context handed to the edition module
# ------------------------------------------------------------------------------------------------

class Ctx:
	def __init__(self, edition: str):
		self.edition = edition
		self.fw = sys.modules[__name__]
		self.root = ROOT
		self.tools_dir = TOOLS_DIR
		self.src_dir = os.path.join(TOOLS_DIR, "src", edition)
		self.curated = read_json(os.path.join(TOOLS_DIR, "curated-%s.json" % edition))
		self._german = None
		self.warnings: list = []

	def src(self, file_name: str):
		"""A copied 5e-bits input file from tools/rules/src/<edition>/."""
		return read_json(os.path.join(self.src_dir, file_name))

	def german(self) -> GermanPack:
		if self._german is None:
			self._german = GermanPack(GERMAN_PACKAGE)
		return self._german

	def warn(self, msg: str) -> None:
		self.warnings.append(msg)


def edition_module(edition: str):
	path = os.path.join(TOOLS_DIR, "ed%s.py" % edition)
	if not os.path.exists(path):
		raise SystemExit("no edition module " + path)
	return load_module("ed%s" % edition, path)


# ------------------------------------------------------------------------------------------------
# Commands
# ------------------------------------------------------------------------------------------------

def fetch(edition: str) -> int:
	mod = edition_module(edition)
	dest = os.path.join(TOOLS_DIR, "src", edition)
	os.makedirs(dest, exist_ok=True)
	for url, file_name in getattr(mod, "FETCH", []):
		if not url.startswith("https://raw.githubusercontent.com/5e-bits/"):
			print("refusing non-5e-bits URL " + url)
			return 1
		req = urllib.request.Request(url, headers={"User-Agent": "table-imp-rules-builder"})
		with urllib.request.urlopen(req, timeout=60) as r:
			raw = r.read()
		json.loads(raw.decode("utf-8"))  # must parse
		with open(os.path.join(dest, file_name), "wb") as f:
			f.write(raw)
		print("fetched %s (%d bytes)" % (file_name, len(raw)))
	return 0


def build(edition: str, check_only: bool = False) -> int:
	mod = edition_module(edition)
	ctx = Ctx(edition)
	data = mod.build(ctx)
	data["format"] = FORMAT
	data["format_version"] = FORMAT_VERSION
	data["official"] = True
	raw = dump(data)
	errors = rules_check().check(data, len(raw))
	# edition sanity floor: an input change must not silently empty a table (e.g. every weapon filed as gear)
	for table, least in sorted(getattr(mod, "MIN_COUNTS", {}).items()):
		have = len(data.get(table) or {})
		if have < least:
			errors.append("%s: %d entries, expected at least %d" % (table, have, least))
	for w in ctx.warnings:
		print("warning: " + w)
	if errors:
		for e in errors[:200]:
			print("error: " + e)
		print("%d error(s) - nothing written" % len(errors))
		return 1
	out = os.path.join(PACK_DIR, mod.OUT_FILE)
	if check_only:
		print("ok: %s would be %d bytes" % (mod.OUT_FILE, len(raw)))
		return 0
	old = None
	if os.path.exists(out):
		with open(out, "rb") as f:
			old = f.read()
	if old == raw:
		print("unchanged: %s (%d bytes)" % (out, len(raw)))
		return 0
	tmp = out + ".tmp"
	with open(tmp, "wb") as f:
		f.write(raw)
	os.replace(tmp, out)
	print("wrote %s (%d bytes, sha256 %s)" % (out, len(raw), hashlib.sha256(raw).hexdigest()))
	return 0


def index() -> int:
	"""Writes size + sha256 of every existing rules package into its "rules_data" entry of
	official-packages/index.json; creates the entry from the edition's INDEX_ENTRY when missing.
	Every other entry stays exactly as it is."""
	with open(INDEX_FILE, "r", encoding="utf-8") as f:
		text = f.read()
	idx = json.loads(text)
	tail = "\n" if text.endswith("\n") else ""  # keep the file's own ending (build_languages.gd writes none)
	entries = idx.get("entries", [])
	changed = False
	for ed in ("2024", "2014"):
		path = os.path.join(TOOLS_DIR, "ed%s.py" % ed)
		if not os.path.exists(path):
			continue
		mod = edition_module(ed)
		pkg = os.path.join(PACK_DIR, mod.OUT_FILE)
		if not os.path.exists(pkg):
			print("skipped %s: package file missing" % mod.OUT_FILE)
			continue
		size, sha = file_digest(pkg)
		template = dict(mod.INDEX_ENTRY)
		found = None
		for e in entries:
			if e.get("type") == "rules_data" and e.get("id") == template["id"]:
				found = e
				break
		if found is None:
			found = template
			entries.append(found)
		else:
			for k, v in template.items():
				found.setdefault(k, v)
			if found.get("version") != template["version"]:
				found["version"] = template["version"]  # the edition module's INDEX_ENTRY carries the package version
				changed = True
		if found.get("size") != size or found.get("sha256") != sha:
			found["size"] = size
			found["sha256"] = sha
			changed = True
		print("%s: %d bytes, sha256 %s" % (mod.OUT_FILE, size, sha))
	if not changed:
		print("index.json unchanged")
		return 0
	idx["entries"] = entries
	tmp = INDEX_FILE + ".tmp"
	with open(tmp, "w", encoding="utf-8") as f:
		f.write(json.dumps(idx, indent="\t", ensure_ascii=False) + tail)
	os.replace(tmp, INDEX_FILE)
	print("wrote " + INDEX_FILE)
	return 0


def main(argv) -> int:
	ap = argparse.ArgumentParser(description="Build the official Table Imp rules packages.")
	ap.add_argument("--edition", choices=["2024", "2014"], help="build this edition's package")
	ap.add_argument("--check", action="store_true", help="build and validate only, write nothing")
	ap.add_argument("--fetch", action="store_true", help="refetch the 5e-bits inputs of --edition first")
	ap.add_argument("--index", action="store_true", help="write size + sha256 into official-packages/index.json")
	args = ap.parse_args(argv)
	rc = 0
	if args.edition and args.fetch:
		rc = fetch(args.edition)
		if rc:
			return rc
	if args.edition:
		rc = build(args.edition, args.check)
		if rc:
			return rc
	if args.index:
		rc = index()
	if not args.edition and not args.index:
		ap.print_help()
		return 2
	return rc


if __name__ == "__main__":
	sys.exit(main(sys.argv[1:]))
