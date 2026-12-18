"""Edition module 5E 2014 (SRD 5.1) for tools/rules/build_rules.py.

Inputs:
- tools/rules/src/2014/5e-SRD-*.json: the 5e-bits 5e-database SRD 5.1 data (classes, level tables, features,
  subclasses, races, subraces, traits, backgrounds, feats, equipment, spells, magic items), MIT-licensed project,
  SRD content CC BY 4.0;
- official-packages/compendium-de-srd521-source.json (read-only): German names of spells, items, magic items,
  classes, subclasses, species, backgrounds, feats and conditions where the slug or the English name matches;
- tools/rules/curated-2014.json: effects, choice points, starting equipment groups and wealth, swap modes,
  species and subraces, the background and the feat, magic item effects, German names and notes missing
  elsewhere, feature id merges and documented data fixes.

Every value the sheet computes is expressed with effects (design 2.5) whose values are value specs, never formula
strings. Features without a sheet number carry a short `note`.
"""

from __future__ import annotations

import copy
import re

OUT_FILE = "rules-dnd5e-2014.json"
RAW = "https://raw.githubusercontent.com/5e-bits/5e-database/main/src/2014/en/"
FETCH = [(RAW + "5e-SRD-%s.json" % n, "5e-SRD-%s.json" % n) for n in (
	"Backgrounds", "Classes", "Equipment", "Feats", "Features", "Levels", "Magic-Items", "Races", "Spells", "Subclasses",
	"Subraces", "Traits")]

SRD_LINE = ("This work includes material taken from the System Reference Document 5.1 (\"SRD 5.1\") by Wizards of the Coast LLC, "
	"available at https://dnd.wizards.com/resources/systems-reference-document. The SRD 5.1 is licensed under the Creative "
	"Commons Attribution 4.0 International License, available at https://creativecommons.org/licenses/by/4.0/legalcode.")
GERMAN_LINE = "German names partly from the German SRD 5.2.1 package:"
TOOLING_LINE = ("Data compiled with the help of the 5e-bits 5e-database project (https://github.com/5e-bits/5e-database, MIT License; "
	"only its SRD content is used). Table Imp is an unofficial, 5E-compatible tool and is not affiliated with Wizards of the Coast.")

INDEX_ENTRY = {
	"title": "5E 2014 rules (SRD 5.1)",
	"names": {"en": "5E 2014 rules (SRD 5.1)", "de": "5E-2014-Regeln (SRD 5.1)"},
	"type": "rules_data", "id": "dnd5e-2014", "system": "dnd5e-2014", "edition": "2014", "version": "1.1.0",
	"download": "https://raw.githubusercontent.com/Ga-Re/Table-Imp/main/official-packages/rules-dnd5e-2014.json",
	"license": "CC-BY-4.0", "license_url": "https://creativecommons.org/licenses/by/4.0/legalcode",
	"attribution": SRD_LINE,
	"descriptions": {
		"en": "Rules data for the character sheet's rules helper: classes, subclasses, races, the background, the feat, equipment, spells and magic items of the SRD 5.1.",
		"de": "Regeldaten für die Regelhilfe des Charakterbogens: Klassen, Unterklassen, Völker, Hintergrund, Talent, Ausrüstung, Zauber und magische Gegenstände des SRD 5.1."},
}

# Smallest table sizes of a correct build (SRD 5.1); the framework refuses to write a file below them.
MIN_COUNTS = {"classes": 12, "subclasses": 12, "species": 9, "backgrounds": 1, "feats": 1, "armor": 13, "weapons": 37,
	"gear": 150, "spells": 300, "magic_items": 300, "features": 250}

ABILITIES = ["str", "dex", "con", "int", "wis", "cha"]
CASTER_CANTRIPS = ("bard", "cleric", "druid", "sorcerer", "warlock", "wizard")
KNOWN_CASTERS = ("bard", "ranger", "sorcerer", "warlock")
MAGIC_CATEGORY = {"wondrous-items": "wondrous-item", "potion": "potion", "ring": "ring", "weapon": "weapon", "armor": "armor",
	"wand": "wand", "staff": "staff", "scroll": "scroll", "rod": "rod", "ammunition": "ammunition"}
# 5e-bits feature ids that only stand for "a subclass feature at this level" (the subclass lists the real one)
PLACEHOLDER_RE = re.compile(r"-improvement-\d+$")
# regular merges of features the level table lists once per step: bardic-inspiration-d8, action-surge-2-uses, metamagic-2 …
STEP_RE = re.compile(r"-(d\d+|\d+-(use|uses|rest|die|dice|type|types|enemies|terrain-type|terrain-types)|\d+)$")


class Builder:
	def __init__(self, ctx):
		self.ctx = ctx
		self.fw = ctx.fw
		self.cur = ctx.curated
		self.de = ctx.german()
		self.out: dict = {}
		self.features: dict = {}
		self.fixes: list = list(self.cur.get("fixes", []))
		self.f5 = {f["index"]: f for f in ctx.src("5e-SRD-Features.json")}

	# -- helpers -----------------------------------------------------------------------------------

	def warn(self, msg: str) -> None:
		self.ctx.warn(msg)

	def nm(self, en: str, de: str, what: str = "") -> dict:
		if not de:
			self.warn("no German name for %s %r" % (what, en))
		return self.fw.name(en, de)

	@staticmethod
	def note(en: str, de: str) -> dict:
		return {"op": "note", "text": {"en": en, "de": de or en}}

	def first_en(self, desc) -> str:
		"""First sentence of a 5e-bits description (a list of paragraphs)."""
		if isinstance(desc, list):
			desc = next((d for d in desc if str(d).strip() and not str(d).lstrip().startswith(("|", "#"))), "")
		return self.fw.first_sentence(str(desc or ""))

	def german_by(self, kind: str, slug: str, en_name: str) -> str:
		"""German name of a compendium entry: same slug, else same English name."""
		e = self.de.get(kind, slug) or self.de.by_en(kind, en_name)
		return str(e.get("name", "")) if e else ""

	# -- items -------------------------------------------------------------------------------------

	def build_items(self) -> None:
		fw = self.fw
		eq5 = self.ctx.src("5e-SRD-Equipment.json")
		alias = self.cur["item_alias"]
		item_de = self.cur["item_de"]
		de_items = {}
		for e in self.de.entries("item"):
			de_items[fw.norm(re.sub(r"\s*\([\d.,]+ GP\)$", "", e["name_en"]))] = e
		armor, weapons, gear = {}, {}, {}

		def de_name(slug: str, en: str) -> str:
			if slug in item_de:
				return item_de[slug]
			e = self.de.get("item", alias.get(slug, slug)) or de_items.get(fw.norm(en))
			return str(e["name"]) if e else ""

		for e in eq5:
			slug = e["index"]
			cat = e["equipment_category"]["index"]
			en = self.cur["item_en"].get(slug, e["name"])
			base = {"name": self.nm(en, de_name(slug, e["name"]), "item"), "weight": fw.weight_lb(e.get("weight")),
				"cost_cp": fw.cost_cp(e.get("cost"))}
			if cat == "armor":
				ac = e["armor_class"]
				if e["armor_category"] == "Shield":
					armor[slug] = dict(base, cat="shield", bonus=int(ac["base"]))
				else:
					armor[slug] = dict(base, cat=e["armor_category"].lower(), base=int(ac["base"]), dex=bool(ac.get("dex_bonus")),
						dex_max=ac.get("max_bonus") if ac.get("dex_bonus") else None, str=int(e.get("str_minimum") or 0),
						stealth_dis=bool(e.get("stealth_disadvantage")))
			elif cat == "weapon":
				props = sorted(p["index"] for p in e.get("properties", []) if p["index"] != "monk")  # "monk" is a 5e-bits tag
				w = dict(base, cat=e["weapon_category"].lower(), kind=e["weapon_range"].lower(), props=props)
				dmg = e.get("damage") or {}
				if dmg:
					w["die"] = str(dmg["damage_dice"])
					w["type"] = dmg["damage_type"]["index"]
				if e.get("two_handed_damage"):
					w["versatile"] = e["two_handed_damage"]["damage_dice"]
				rng = e.get("range") or {}
				if w["kind"] == "ranged" and rng.get("long"):
					w["range"] = [int(rng["normal"]), int(rng["long"])]
				thr = e.get("throw_range") or {}
				if thr.get("long"):
					w["thrown"] = [int(thr["normal"]), int(thr["long"])]
				if "ammunition" in props:
					w["ammo"] = self.cur["weapon_ammo"][slug]
				weapons[slug] = w
			else:
				sub = (e.get("gear_category") or {}).get("index") or e.get("tool_category") or e.get("vehicle_category") or cat
				g = dict(base, cat=fw.slugify(str(sub).lower()))
				if e.get("contents"):
					g["pack"] = [{"ref": c["item"]["index"], "n": int(c["quantity"])} for c in e["contents"]]
				if e.get("quantity") and int(e["quantity"]) > 1:
					g["count"] = int(e["quantity"])
				gear[slug] = g
		for slug, patch in self.cur.get("item_patch", {}).items():
			table = armor if slug in armor else weapons if slug in weapons else gear
			if slug not in table:
				self.warn("item patch for unknown item %s" % slug)
				continue
			table[slug].update(copy.deepcopy(patch))
		for slug, g in gear.items():
			for c in g.get("pack", []):
				if c["ref"] not in gear and c["ref"] not in weapons and c["ref"] not in armor:
					self.warn("pack %s: unknown content %s" % (slug, c["ref"]))
		self.out["armor"] = armor
		self.out["weapons"] = weapons
		self.out["gear"] = gear

	# -- spells ------------------------------------------------------------------------------------

	def build_spells(self) -> None:
		fw = self.fw
		spells = {}
		spell_de = self.cur["spell_de"]
		for s5 in self.ctx.src("5e-SRD-Spells.json"):
			slug = s5["index"]
			lvl = int(s5["level"])
			de = spell_de.get(slug) or self.german_by("spell", slug, s5["name"])
			s = {"name": self.nm(s5["name"], de, "spell"), "level": lvl, "school": s5["school"]["index"],
				"classes": sorted(c["index"] for c in s5.get("classes", [])),
				"ritual": bool(s5.get("ritual")), "concentration": bool(s5.get("concentration"))}
			dc = s5.get("dc") or {}
			if dc.get("dc_type"):
				s["save"] = dc["dc_type"]["index"]
			if s5.get("attack_type"):
				s["attack"] = s5["attack_type"]
			dmg = s5.get("damage")
			parts = dmg if isinstance(dmg, list) else [dmg] if isinstance(dmg, dict) else []
			for b in parts:
				dtype = (b.get("damage_type") or {}).get("index", "")
				table = b.get("damage_at_slot_level") or b.get("damage_at_character_level") or {}
				if not dtype or not table:
					continue
				dice = table.get(str(lvl)) or table[sorted(table, key=int)[0]]
				dice = str(dice).split(" OR ")[0].replace(" ", "")
				s["damage"] = {"dice": dice, "type": dtype, "scale": "cantrip" if lvl == 0 else "slot"}
				break
			rf = fw.range_ft(s5.get("range"))
			if rf is not None:
				s["range_ft"] = rf
			patch = self.cur.get("spell_patch", {}).get(slug)
			if patch:
				s.update(copy.deepcopy(patch))
			spells[slug] = s
		self.out["spells"] = spells

	# -- classes, subclasses, features -------------------------------------------------------------

	def feature_id(self, index: str, cls: str):
		"""5e-bits feature index -> package feature id (None for a subclass placeholder)."""
		alias = self.cur["feature_alias"]
		if index in alias:
			return alias[index]
		m = re.match(r"^([a-z]+)-ability-score-improvement-\d+$", index)
		if m:
			return "ability-score-improvement-" + m.group(1)
		if PLACEHOLDER_RE.search(index):
			return None
		m = re.match(r"^(barbarian|monk|paladin|ranger)-extra-attack$", index)
		if m:
			return "extra-attack-" + m.group(1)
		m = re.match(r"^(%s)-(unarmored-defense|evasion|timeless-body|lands-stride|fighting-style|expertise)(-\d+)?$" % "|".join(
			("barbarian", "bard", "druid", "fighter", "monk", "paladin", "ranger", "rogue")), index)
		if m:
			return "%s-%s" % (m.group(2), m.group(1))
		if index.startswith("spellcasting-"):
			return index
		return STEP_RE.sub("", index)

	def make_feature(self, fid: str, owner: tuple, level: int, f5) -> None:
		"""A class/subclass feature: curated name/effects/note, else a note from the 5e-bits text."""
		cf = self.cur["features"].get(fid)
		if cf is None:
			self.warn("feature %s not curated" % fid)
			cf = {}
		if fid in self.features:
			old = self.features[fid]
			if old["owner"] != "%s:%s" % owner:
				self.warn("feature %s has two owners: %s, %s:%s" % (fid, old["owner"], owner[0], owner[1]))
			return
		en = cf.get("en") or re.sub(r"\s*\(.*\)$", "", f5["name"] if f5 else fid)
		if en.startswith("Spellcasting:"):
			en = "Spellcasting"
		feat = {"name": self.nm(en, cf.get("de", ""), "feature"), "owner": "%s:%s" % owner, "level": level,
			"text_ref": {"kind": owner[0], "slug": owner[1]}}
		if "kind" in cf:
			feat["kind"] = cf["kind"]
		if cf.get("effects"):
			feat["effects"] = copy.deepcopy(cf["effects"])
		if not feat.get("effects"):
			kn = self.cur["kind_notes"].get(cf.get("kind", ""), {})  # generic texts of asi / subclass / spellcasting rows
			en_text = cf.get("note_en") or kn.get("en") or self.first_en(f5.get("desc") if f5 else "")
			de_text = cf.get("note_de") or kn.get("de", "")
			if not de_text:
				self.warn("feature %s: no German note" % fid)
			feat["effects"] = [self.note(en_text or en, de_text or cf.get("de") or en)]
		self.features[fid] = feat

	def build_classes(self) -> None:
		fw = self.fw
		cl5 = {c["index"]: c for c in self.ctx.src("5e-SRD-Classes.json")}
		levels = self.ctx.src("5e-SRD-Levels.json")
		cur_cls = self.cur["classes"]
		sub_src = {v["src"]: k for k, v in self.cur["subclasses"].items()}
		rows_by: dict = {}
		for l in levels:
			o = ("subclass", l["subclass"]["index"]) if "subclass" in l else ("class", l["class"]["index"])
			rows_by.setdefault(o, {})[l["level"]] = l
		classes, subclasses = {}, {}
		for cs in sorted(cl5):
			c5 = cl5[cs]
			cc = cur_cls[cs]
			rows = rows_by[("class", cs)]
			# features in level order
			out_rows = []
			asi = []
			for lv in range(1, 21):
				r = rows[lv]
				fids = []
				for f in r["features"]:
					fid = self.feature_id(f["index"], cs)
					if fid is None:
						continue
					self.make_feature(fid, ("class", cs), lv, self.f5.get(f["index"]))
					if fid not in fids:
						fids.append(fid)
					if fid.startswith("ability-score-improvement"):
						asi.append(lv)
				row = {"f": fids}
				sc = r.get("spellcasting")
				if cc.get("cast"):
					sc = sc or {}
					if cs in CASTER_CANTRIPS:
						row["c"] = int(sc.get("cantrips_known", 0))
					if cs in KNOWN_CASTERS:
						row["k"] = int(sc.get("spells_known", 0))
					slots = [int(sc.get("spell_slots_level_%d" % i, 0)) for i in range(1, 10)]
					while slots and slots[-1] == 0:
						slots.pop()
					if cc["cast"]["type"] == "pact":
						row["pact"] = [slots[-1] if slots else 0, len(slots)]
					else:
						row["s"] = slots
				out_rows.append(row)
			# class table columns
			columns = {}
			for key, col in cc.get("column_map", {}).items():
				vals = [rows[lv].get("class_specific", {}).get(key, 0) for lv in range(1, 21)]
				if vals and isinstance(vals[0], dict):  # {"dice_count", "dice_value"}
					vals = ["%dd%d" % (v["dice_count"], v["dice_value"]) for v in vals]
				columns[col] = vals
			for col, vals in cc.get("columns_extra", {}).items():
				columns[col] = list(vals)
			for col, fix in cc.get("columns_fix", {}).items():
				for i, v in fix.items():
					columns[col][int(i) - 1] = v
			for i, row in enumerate(out_rows):
				if columns:
					row["x"] = {col: vals[i] for col, vals in columns.items()}
			for i, fix in cc.get("rows_fix", {}).items():
				out_rows[int(i) - 1].update(copy.deepcopy(fix))
			profs = [p["index"] for p in c5["proficiencies"]]
			armor = []
			for p in profs:
				armor += {"light-armor": ["light"], "medium-armor": ["medium"], "heavy-armor": ["heavy"],
					"all-armor": ["light", "medium", "heavy"], "shields": ["shield"]}.get(p, [])
			weapons = [{"simple-weapons": "simple", "martial-weapons": "martial"}[p] for p in profs if p in ("simple-weapons", "martial-weapons")]
			skills = {}
			for pc in c5["proficiency_choices"]:
				opts = [o["item"]["index"] for o in pc["from"].get("options", []) if o.get("option_type") == "reference"]
				if opts and all(o.startswith("skill-") for o in opts):
					sk = [o[6:] for o in opts]
					skills = {"n": int(pc["choose"]), "from": "skills" if len(sk) == 18 else sk}
			mc5 = c5.get("multi_classing", {})
			req = {}
			if mc5.get("prerequisites"):
				req = {"all": {p["ability_score"]["index"]: int(p["minimum_score"]) for p in mc5["prerequisites"]}}
			elif mc5.get("prerequisite_options"):
				req = {"any": {o["ability_score"]["index"]: int(o["minimum_score"]) for o in mc5["prerequisite_options"]["from"]["options"]}}
			gain: dict = {"armor": [], "weapons": [], "tools": []}
			for p in mc5.get("proficiencies", []):
				i = p["index"]
				if i in ("light-armor", "medium-armor", "heavy-armor"):
					gain["armor"].append(i.split("-")[0])
				elif i == "shields":
					gain["armor"].append("shield")
				elif i in ("simple-weapons", "martial-weapons"):
					gain["weapons"].append(i.split("-")[0])
				elif i in self.cur["weapon_prof"]:
					gain["weapons"].append(self.cur["weapon_prof"][i])
				elif i == "thieves-tools":
					gain["tools"].append(i)
			if cc.get("mc_choose"):
				gain["choose"] = copy.deepcopy(cc["mc_choose"])
			gain = {k: v for k, v in gain.items() if v}
			de_cls = self.german_by("class", cs, c5["name"])
			cls = {"name": self.nm(c5["name"], de_cls, "class"), "hd": int(c5["hit_die"]),
				"primary": cc["primary"], "saves": [s["index"] for s in c5["saving_throws"]],
				"skills": skills, "armor": armor, "weapons": weapons,
				"weapon_items": sorted(self.cur["weapon_prof"][p] for p in profs if p in self.cur["weapon_prof"]),
				"tools": sorted(p for p in profs if p in ("thieves-tools", "herbalism-kit")),
				"mc": {"req": req, "gain": gain}, "subclass_level": int(cc["subclass_level"]), "asi": asi,
				"subclasses": sorted(sub_src[s["index"]] for s in c5["subclasses"]),
				"equip": copy.deepcopy(cc["equip"]), "levels": out_rows, "columns": columns}
			if cc.get("tool_choice"):
				cls["tool_choice"] = copy.deepcopy(cc["tool_choice"])
			if cc.get("cast"):
				cast = copy.deepcopy(cc["cast"])
				cast["ability"] = c5["spellcasting"]["spellcasting_ability"]["index"]
				cast.setdefault("list", cs)
				cls["cast"] = cast
			if cc.get("effects"):
				cls["effects"] = copy.deepcopy(cc["effects"])
			classes[cs] = cls
		# subclasses
		for ss, sc_cur in sorted(self.cur["subclasses"].items()):
			src = sc_cur["src"]
			rows = rows_by.get(("subclass", src), {})
			cs = sc_cur["class"]
			feats_by_level: dict = {}
			for lv in sorted(rows):
				for f in rows[lv]["features"]:
					fid = self.feature_id(f["index"], cs)
					if fid is None:
						continue
					self.make_feature(fid, ("subclass", ss), lv, self.f5.get(f["index"]))
					lst = feats_by_level.setdefault(str(lv), [])
					if fid not in lst:
						lst.append(fid)
			for lv, fids in sc_cur.get("features_add", {}).items():
				for fid in fids:
					self.make_feature(fid, ("subclass", ss), int(lv), None)
					feats_by_level.setdefault(lv, []).append(fid)
			de = sc_cur.get("de") or self.german_by("subclass", ss, sc_cur["en"])
			sc = {"name": self.nm(sc_cur["en"], de, "subclass"), "class": cs,
				"features": {k: v for k, v in sorted(feats_by_level.items(), key=lambda kv: int(kv[0]))}}
			for k in ("spells", "spells_by_land", "choice", "lands", "land_names", "effects"):
				if k in sc_cur:
					sc[k] = copy.deepcopy(sc_cur[k])
			subclasses[ss] = sc
		self.out["classes"] = classes
		self.out["subclasses"] = subclasses

	def check_subclass_spells(self) -> None:
		"""The curated subclass spell tables must contain what 5e-bits lists (plus documented fixes)."""
		sub5 = {s["index"]: s for s in self.ctx.src("5e-SRD-Subclasses.json")}
		for ss, sc in sorted(self.out["subclasses"].items()):
			src = self.cur["subclasses"][ss]["src"]
			have = set()
			for refs in (sc.get("spells") or {}).values():
				have.update(refs)
			for table in (sc.get("spells_by_land") or {}).values():
				for refs in table.values():
					have.update(refs)
			for e in sc.get("effects", []):
				if e.get("op") == "spell_list_extra":
					have.update(e.get("refs", []))
			want = {s["spell"]["index"] for s in sub5.get(src, {}).get("spells", [])}
			if want - have:
				self.warn("subclass %s misses input spells %s" % (ss, sorted(want - have)))

	# -- species, backgrounds, feats ----------------------------------------------------------------

	def build_species(self) -> None:
		fw = self.fw
		tr5 = {t["index"]: t for t in self.ctx.src("5e-SRD-Traits.json")}
		species = {}
		for sp, s in sorted(self.cur["species"].items()):
			out = copy.deepcopy({k: v for k, v in s.items() if k not in ("traits", "en", "de", "lineages")})
			out["name"] = self.nm(s["en"], s.get("de") or self.german_by("species", sp, s["en"]), "species")
			out["traits"] = [self.make_trait(t, sp, tr5) for t in s.get("traits", [])]
			lins = {}
			for ln, l in sorted(s.get("lineages", {}).items()):
				lo = copy.deepcopy({k: v for k, v in l.items() if k not in ("traits", "en", "de")})
				lo["name"] = self.nm(l["en"], l["de"], "subrace")
				lo["traits"] = [self.make_trait(t, sp, tr5) for t in l.get("traits", [])]
				lins[ln] = lo
			if lins:
				out["lineages"] = lins
			species[sp] = out
		self.out["species"] = species

	def make_trait(self, t: dict, sp: str, tr5: dict) -> str:
		tid = t["id"]
		src = tr5.get(t.get("src", tid), {})
		effects = copy.deepcopy(t["effects"]) if t.get("effects") else [
			self.note(t.get("note_en") or self.first_en(src.get("desc")) or t["en"], t.get("note_de") or t["de"])]
		if not t.get("effects") and not t.get("note_de"):
			self.warn("trait %s: no German note" % tid)
		self.features[tid] = {"name": self.nm(t["en"], t["de"], "trait"), "owner": "species:" + sp, "level": 1,
			"text_ref": {"kind": "species", "slug": sp}, "effects": effects}
		return tid

	def build_backgrounds(self) -> None:
		bgs = {}
		for bs, b in sorted(self.cur["backgrounds"].items()):
			out = copy.deepcopy({k: v for k, v in b.items() if k not in ("en", "de")})
			out["name"] = self.nm(b["en"], b.get("de") or self.german_by("background", bs, b["en"]), "background")
			bgs[bs] = out
		self.out["backgrounds"] = bgs

	def build_feats(self) -> None:
		feats = {}
		for fs, f in sorted(self.cur["feats"].items()):
			out = copy.deepcopy({k: v for k, v in f.items() if k not in ("en", "de")})
			out["name"] = self.nm(f["en"], f.get("de") or self.german_by("feat", fs, f["en"]), "feat")
			feats[fs] = out
		self.out["feats"] = feats

	# -- magic items -------------------------------------------------------------------------------

	def build_magic_items(self) -> None:
		fw = self.fw
		mi5 = self.ctx.src("5e-SRD-Magic-Items.json")
		fams = self.cur["magic_item_families"]  # 5e-bits family index -> {slug, base, plus}
		rename = {k: v["slug"] for k, v in fams.items() if v.get("slug")}
		effects = self.cur["magic_item_effects"]
		item_de = self.cur["magic_item_de"]
		bases = self.cur["magic_item_base"]
		classes = sorted(self.out["classes"])
		de_mi = {}
		for e in self.de.entries("magic_item"):
			de_mi.setdefault(fw.norm(e["name_en"]), e)
		family_de = {}
		for e in self.de.entries("magic_item"):
			fam = (e.get("data") or {}).get("variant_of")
			if fam and fw.norm(fam) not in family_de:
				family_de[fw.norm(fam)] = re.sub(r"\s*\([^)]*\)$", "", str(e["name"]))

		def attune_of(detail: str):
			t = fw.norm(detail)
			if "requires attunement" not in t:
				return False, []
			m = re.search(r"requires attunement by (.+?)\)", t)
			if not m:
				return True, []
			who = m.group(1)
			res = set()
			if "spellcaster" in who:
				res.add("spellcaster")
			for c in classes:
				if re.search(r"\b%s\b" % c, who):
					res.add(c)
			if "dwarf" in who:
				res.add("species:dwarf")
			return True, sorted(res)

		def subst_plus(effs: list, plus: int) -> list:
			res = copy.deepcopy(effs)
			for e in res:
				for k in ("value", "max", "n"):
					if e.get(k) == "@plus":
						e[k] = plus
			return res

		out = {}
		parent_of = {}
		for m5 in mi5:
			for v in m5.get("variants", []):
				parent_of[v["index"]] = m5["index"]
		by5 = {m["index"]: m for m in mi5}
		for m5 in mi5:
			idx = m5["index"]
			slug = rename.get(idx, idx)
			en = self.cur["magic_item_en"].get(idx, m5["name"])
			de = item_de.get(slug) or self.german_by("magic_item", slug, en)
			if not de and fw.norm(en) in family_de:
				de = family_de[fw.norm(en)]
			kind_line = str((m5.get("desc") or [""])[0])
			att, by = attune_of(kind_line)
			parent = parent_of.get(idx)
			if parent and not att:  # a variant's kind line may omit the attunement of its family
				att, by = attune_of(str((by5[parent].get("desc") or [""])[0]))
			m = {"name": self.nm(en, de, "magic item"), "attune": att,
				"category": MAGIC_CATEGORY.get(m5["equipment_category"]["index"], fw.slugify(m5["equipment_category"]["name"])),
				"rarity": fw.slugify(m5["rarity"]["name"])}
			if by:
				m["attune_by"] = by
			fam = fams.get(idx) or (fams.get(parent) if parent else None) or {}
			if bases.get(slug) or fam.get("base"):
				m["base"] = bases.get(slug) or fam["base"]
			if m5.get("variants"):
				m["variants"] = sorted(rename.get(v["index"], v["index"]) for v in m5["variants"])
				if fam.get("plus"):
					m["plus"] = list(fam["plus"])
			if parent:
				m["variant_of"] = rename.get(parent, parent)
				pm = re.search(r"-(\d)$", idx)
				if fam.get("plus") and pm:
					m["plus"] = [int(pm.group(1))]
			effs = effects.get(slug)
			if effs is None and parent:
				effs = effects.get(rename.get(parent, parent))
			if effs:
				m["effects"] = subst_plus(effs, m["plus"][0]) if parent and m.get("plus") else copy.deepcopy(effs)
			out[slug] = m
		for slug in effects:
			if slug not in out:
				self.warn("magic item effects for unknown item %s" % slug)
		self.out["magic_items"] = out

	# -- core, lists, aliases ----------------------------------------------------------------------

	def build_core(self) -> None:
		c = copy.deepcopy(self.cur["core"])
		names = c.setdefault("names", {})
		names["tool"] = {}
		for kind in ("artisan", "other", "gaming", "instruments"):
			for t in c["tools"][kind]:
				g = self.out["gear"].get(t)
				if g is None:
					self.warn("tool %s missing in gear" % t)
					continue
				names["tool"][t] = g["name"]
		names["condition"] = {e["id"].split(":")[-1]: self.fw.name(e["name_en"], e["name"]) for e in self.de.entries("condition")}
		self.out["core"] = c

	def build_lists(self) -> None:
		lists = copy.deepcopy(self.cur["lists"])
		w = self.out["weapons"]
		lists["simple_weapons"] = sorted(s for s, x in w.items() if x["cat"] == "simple")
		lists["martial_weapons"] = sorted(s for s, x in w.items() if x["cat"] == "martial")
		lists["martial_melee_weapons"] = sorted(s for s, x in w.items() if x["cat"] == "martial" and x["kind"] == "melee")
		lists["simple_melee_weapons"] = sorted(s for s, x in w.items() if x["cat"] == "simple" and x["kind"] == "melee")
		t = self.out["core"]["tools"]
		lists["artisan_tools"] = list(t["artisan"])
		lists["other_tools"] = list(t["other"])
		lists["gaming"] = list(t["gaming"])
		lists["instruments"] = list(t["instruments"])
		lists["artisan_or_instrument"] = sorted(t["artisan"] + t["instruments"])
		lists["all_tools"] = sorted(t["artisan"] + t["other"] + t["gaming"] + t["instruments"])
		lg = self.out["core"]["languages"]
		lists["standard_languages"] = list(lg["standard"])
		lists["rare_languages"] = list(lg["rare"])
		lists["languages"] = sorted(lg["standard"] + lg["rare"])
		lists["skills"] = sorted(self.out["core"]["skills"])
		lists["abilities"] = list(ABILITIES)
		lists["general_feats"] = sorted(s for s, f in self.out["feats"].items() if f["category"] == "general")
		sp = self.out["spells"]
		for cls in self.out["classes"]:
			lst = sorted(s for s, x in sp.items() if cls in x["classes"])
			if lst:
				lists["%s_spells" % cls] = lst
				cantrips = [s for s in lst if sp[s]["level"] == 0]
				if cantrips:
					lists["%s_cantrips" % cls] = cantrips
		lists["magical_secrets"] = sorted(s for s, x in sp.items() if x["classes"])
		lists["all_cantrips"] = sorted(s for s, x in sp.items() if x["classes"] and x["level"] == 0)
		lists["ritual_spells_1"] = sorted(s for s, x in sp.items() if x["classes"] and x["level"] == 1 and x["ritual"])
		lists["damage_types"] = sorted(self.out["core"]["names"]["damage"])
		g = self.out["gear"]
		lists["holy_symbols"] = sorted(s for s, x in g.items() if x["cat"] == "holy-symbols")
		lists["druidic_foci"] = sorted(s for s, x in g.items() if x["cat"] == "druidic-foci")
		lists["arcane_foci"] = sorted(s for s, x in g.items() if x["cat"] == "arcane-foci")
		self.out["lists"] = {k: v for k, v in sorted(lists.items())}

	def link_options(self) -> None:
		"""Option features (kind "option", e.g. fighting-style-archery) get `option_of`: the first feature (sorted by id)
		whose `choose kind:"feature"` offers them; their text is a part of that feature's section."""
		for pid, p in sorted(self.features.items()):
			for e in p.get("effects", []):
				frm = e.get("from")
				if isinstance(frm, str):
					frm = self.out["lists"].get(frm)
				if e.get("op") == "choose" and e.get("kind") == "feature" and isinstance(frm, list):
					for oid in frm:
						o = self.features.get(oid)
						if o is not None and o.get("kind") == "option" and "option_of" not in o:
							o["option_of"] = pid
		for fid, f in sorted(self.features.items()):
			if f.get("kind") == "option" and "option_of" not in f:
				self.warn("option feature %s is offered by no choice" % fid)

	def cross_check_inputs(self) -> None:
		"""The curated races, subraces, background and feat must cover what the 5e-bits SRD 5.1 files list."""
		def same(label: str, have, want) -> None:
			have, want = set(have), set(want)
			if have != want:
				self.warn("%s differ from the 5e-bits input: missing %s, extra %s" % (label, sorted(want - have), sorted(have - want)))
		src = self.ctx.src
		same("feats", self.out["feats"], [f["index"] for f in src("5e-SRD-Feats.json")])
		same("backgrounds", self.out["backgrounds"], [b["index"] for b in src("5e-SRD-Backgrounds.json")])
		same("races", self.out["species"], [r["index"] for r in src("5e-SRD-Races.json")])
		same("subraces", [ln for s in self.out["species"].values() for ln in s.get("lineages", {})],
			[s["index"] for s in src("5e-SRD-Subraces.json")])
		races = {r["index"]: r for r in src("5e-SRD-Races.json")}
		for sp, s in sorted(self.out["species"].items()):
			r5 = races.get(sp)
			if r5 is None:
				continue
			asi5 = {a["ability_score"]["index"]: a["bonus"] for a in r5["ability_bonuses"]}
			if asi5 != s.get("asi", {}):
				self.warn("race %s: ability bonuses %s differ from the input %s" % (sp, s.get("asi"), asi5))
			if int(r5["speed"]) != int(s["speed"]):
				self.warn("race %s: speed %s differs from the input %s" % (sp, s["speed"], r5["speed"]))
		for s5 in src("5e-SRD-Subraces.json"):
			sp = s5["race"]["index"]
			l = self.out["species"].get(sp, {}).get("lineages", {}).get(s5["index"], {})
			asi5 = {a["ability_score"]["index"]: a["bonus"] for a in s5["ability_bonuses"]}
			if asi5 != l.get("asi", {}):
				self.warn("subrace %s: ability bonuses %s differ from the input %s" % (s5["index"], l.get("asi"), asi5))
		for c5 in src("5e-SRD-Classes.json"):
			c = self.out["classes"][c5["index"]]
			if len(c["levels"]) != 20:
				self.warn("class %s: %d level rows" % (c5["index"], len(c["levels"])))

	def check_names(self) -> None:
		for table in ("classes", "subclasses", "species", "backgrounds", "feats", "features", "spells", "armor", "weapons", "gear", "magic_items"):
			for slug, e in sorted((self.out.get(table) or {}).items()):
				n = e.get("name", {})
				if not n.get("de"):
					self.warn("%s.%s without German name" % (table, slug))

	def run(self) -> dict:
		cur = self.cur
		self.build_items()
		self.build_spells()
		self.build_feats()
		self.build_classes()
		self.check_subclass_spells()
		self.build_species()
		self.build_backgrounds()
		self.build_magic_items()
		self.build_core()
		self.build_lists()
		for fid, f in cur.get("features_extra", {}).items():
			if fid in self.features:
				self.warn("extra feature %s already exists" % fid)
			feat = copy.deepcopy(f)
			feat["name"] = self.fw.name(feat.pop("en"), feat.pop("de"))
			self.features[fid] = feat
		self.out["features"] = self.features
		self.link_options()
		self.cross_check_inputs()
		self.check_names()
		attribution = SRD_LINE + " " + GERMAN_LINE + " " + self.de.attribution + " " + TOOLING_LINE
		self.out.update({
			"id": "dnd5e-2014", "version": cur["version"], "edition": "2014", "system": "dnd5e-2014",
			"title": {"en": "5E 2014 (SRD 5.1)", "de": "5E 2014 (SRD 5.1)"},
			"license": "CC-BY-4.0", "license_url": "https://creativecommons.org/licenses/by/4.0/legalcode",
			"attribution": attribution,
			"aliases": copy.deepcopy(cur["aliases"]),
			"fixes": {"note": "Documented data bugs of the inputs that this file corrects.", "items": self.fixes},
		})
		return self.out


def build(ctx) -> dict:
	return Builder(ctx).run()
