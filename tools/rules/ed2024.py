"""Edition module 5E 2024 (SRD 5.2.1) for tools/rules/build_rules.py.

Inputs:
- tools/rules/src/2024/5e-SRD-*.json: the 5e-bits 5e-database SRD 5.2.1 data (classes, level tables,
  features, subclasses, species, equipment, spells, magic items), MIT-licensed project, SRD content CC BY 4.0;
- official-packages/compendium-de-srd521-source.json (read-only): German names, the 2024 spell index
  (level, school, classes, ritual, concentration, save), item cost/weight, magic item attunement/rarity/variants,
  the '### Stufe N: <Name>' feature headings;
- tools/rules/curated-2024.json: effects, choice points, equipment options, swap modes, species, backgrounds,
  feats, magic item effects, German names missing elsewhere and documented data fixes;
- tools/rules/options-2024.json: the option lists the German package has no texts for (Eldritch Invocations,
  Metamagic) with their own English and German short texts, prerequisites and the class columns that count them.

Every value the sheet computes is expressed with effects (design 2.5) whose values are value specs, never
formula strings. Features without a sheet number carry a short `note`.
"""

from __future__ import annotations

import copy
import os
import re

OUT_FILE = "rules-dnd5e-2024.json"
RAW = "https://raw.githubusercontent.com/5e-bits/5e-database/main/src/2024/en/"
FETCH = [(RAW + "5e-SRD-%s.json" % n, "5e-SRD-%s.json" % n) for n in (
	"Backgrounds", "Classes", "Equipment", "Feats", "Features", "Levels", "Magic-Items", "Proficiencies", "Species",
	"Spells", "Subclasses", "Subspecies", "Traits", "Weapon-Mastery-Properties")]

SRD_LINE = ("This work includes material from the System Reference Document 5.2.1 (\"SRD 5.2.1\") by Wizards of the Coast LLC, "
	"available at https://www.dndbeyond.com/srd. The SRD 5.2.1 is licensed under the Creative Commons Attribution 4.0 "
	"International License, available at https://creativecommons.org/licenses/by/4.0/legalcode.")
TOOLING_LINE = ("Data compiled with the help of the 5e-bits 5e-database project (https://github.com/5e-bits/5e-database, MIT License; "
	"only its SRD content is used). Table Imp is an unofficial, 5E-compatible tool and is not affiliated with Wizards of the Coast.")

INDEX_ENTRY = {
	"title": "5E 2024 rules (SRD 5.2.1)",
	"names": {"en": "5E 2024 rules (SRD 5.2.1)", "de": "5E-2024-Regeln (SRD 5.2.1)"},
	"type": "rules_data", "id": "dnd5e-2024", "system": "dnd5e-2024", "edition": "2024", "version": "1.1.0",
	"download": "https://raw.githubusercontent.com/Ga-Re/Table-Imp/main/official-packages/rules-dnd5e-2024.json",
	"license": "CC-BY-4.0", "license_url": "https://creativecommons.org/licenses/by/4.0/legalcode",
	"attribution": SRD_LINE,
	"descriptions": {
		"en": "Rules data for the character sheet's rules helper: classes, subclasses, species, backgrounds, feats, equipment, spells and magic items of the SRD 5.2.1.",
		"de": "Regeldaten für die Regelhilfe des Charakterbogens: Klassen, Unterklassen, Spezies, Hintergründe, Talente, Ausrüstung, Zauber und magische Gegenstände des SRD 5.2.1."},
}

# Smallest table sizes of a correct build (SRD 5.2.1); the framework refuses to write a file below them.
MIN_COUNTS = {"classes": 12, "subclasses": 12, "species": 9, "backgrounds": 4, "feats": 17, "armor": 13, "weapons": 38,
	"gear": 100, "spells": 300, "magic_items": 300, "features": 200}

ABILITIES = ["str", "dex", "con", "int", "wis", "cha"]
ABILITY_WORDS = {"strength": "str", "dexterity": "dex", "constitution": "con", "intelligence": "int", "wisdom": "wis", "charisma": "cha"}
CASTERS_SUBCLASS_PLACEHOLDER = "-subclass"


class Builder:
	def __init__(self, ctx):
		self.ctx = ctx
		self.fw = ctx.fw
		self.cur = ctx.curated
		self.de = ctx.german()
		self.out: dict = {}
		self.features: dict = {}
		self.fixes: list = list(self.cur.get("fixes", []))
		self.opts: dict = ctx.fw.read_json(os.path.join(ctx.tools_dir, "options-2024.json"))
		for cls, cols in self.opts.get("columns", {}).items():
			self.cur["classes"][cls].setdefault("columns_extra", {}).update(copy.deepcopy(cols))

	# -- helpers -----------------------------------------------------------------------------------

	def warn(self, msg: str) -> None:
		self.ctx.warn(msg)

	def nm(self, en: str, de: str) -> dict:
		if not de:
			self.warn("no German name for %r" % en)
		return self.fw.name(en, de)

	def note(self, en: str, de: str) -> dict:
		return {"op": "note", "text": {"en": en, "de": de or en}}

	# -- items -------------------------------------------------------------------------------------

	def build_items(self) -> None:
		fw = self.fw
		eq5 = {e["index"]: e for e in self.ctx.src("5e-SRD-Equipment.json")}
		alias = self.cur["gear_alias"]  # 5e-bits index -> German slug
		self.map5 = {}  # 5e-bits index -> package slug
		by_en = {}
		for e in self.de.entries("item"):
			by_en[fw.norm(re.sub(r"\s*\([\d.,]+ GP\)$", "", e["name_en"]))] = e["id"].split(":")[-1]
		for idx, e in eq5.items():
			slug = alias.get(idx) or by_en.get(fw.norm(e["name"])) or (idx if self.de.get("item", idx) else "")
			if slug:
				self.map5[idx] = slug
		armor, weapons, gear = {}, {}, {}
		masteries = {}
		for e in self.de.entries("item"):
			slug = e["id"].split(":")[-1]
			d = e["data"]
			cat = str(d.get("category", ""))
			en = re.sub(r"\s*\([\d.,]+ GP\)$", "", e["name_en"])
			src = eq5.get(slug) or eq5.get(next((k for k, v in self.map5.items() if v == slug), ""), {})
			base = {"name": self.nm(en, e["name"]), "weight": fw.weight_lb(d.get("weight")), "cost_cp": fw.cost_cp(d.get("cost"))}
			cats5 = [c["index"] for c in src.get("equipment_categories", [])]
			if cat == "Weapon" and "weapons" not in cats5:
				# fix: acid, alchemist's fire, holy water, oil, net and torch are filed as weapons in the German data,
				# but they are adventuring gear (no weapon category, no mastery) in the SRD 5.2.1
				cat = "Adventuring Gear"
			if cat == "Armor":
				ac = src.get("armor_class", {})
				cats = [c["index"] for c in src.get("equipment_categories", [])]
				if "shields" in cats or slug == "shield":
					# fix: the Open5e / German data say "Heavy" for the shield; it is its own category
					a = dict(base, cat="shield", bonus=int(ac.get("base", 2)))
				else:
					kind = "light" if "light-armor" in cats else "medium" if "medium-armor" in cats else "heavy"
					a = dict(base, cat=kind, base=int(ac["base"]), dex=bool(ac.get("dex_bonus")),
						dex_max=ac.get("max_bonus") if ac.get("dex_bonus") else None,
						str=int(src.get("str_minimum") or 0), stealth_dis=bool(src.get("stealth_disadvantage")))
				armor[slug] = a
			elif cat == "Weapon":
				cats = [c["index"] for c in src.get("equipment_categories", [])]
				props = sorted(p["index"] for p in src.get("properties", []))
				w = dict(base, cat="martial" if "martial-weapons" in cats else "simple",
					kind="ranged" if "ranged-weapons" in cats else "melee", props=props)
				dmg = src.get("damage") or {}
				if dmg:
					w["die"] = dmg["damage_dice"]
					w["type"] = dmg["damage_type"]["index"]
				if src.get("two_handed_damage"):
					w["versatile"] = src["two_handed_damage"]["damage_dice"]
				rng = src.get("range") or {}
				if w["kind"] == "ranged" and rng.get("long"):
					w["range"] = [int(rng["normal"]), int(rng["long"])]
				thr = src.get("throw_range") or {}
				if thr.get("long"):
					w["thrown"] = [int(thr["normal"]), int(thr["long"])]
				if src.get("ammunition"):
					w["ammo"] = self.map5.get(src["ammunition"].get("index", ""), src["ammunition"].get("index", ""))
				if src.get("mastery"):
					w["mastery"] = src["mastery"]["index"]
					masteries[w["mastery"]] = (d.get("en") or {}).get("mastery") or src["mastery"]["name"], d.get("mastery", "")
				weapons[slug] = w
			else:
				g = dict(base, cat=fw.slugify(cat.lower()))
				if d.get("variant_of"):
					g["variant_of"] = fw.slugify(d["variant_of"])
				if src.get("contents"):
					g["pack"] = [{"ref": self.map5.get(c["item"]["index"], c["item"]["index"]), "n": int(c["quantity"])}
						for c in src["contents"]]
				if src.get("quantity") and any(c["index"] == "ammunition" for c in src.get("equipment_categories", [])):
					g["count"] = int(src["quantity"])
				gear[slug] = g
		for slug, g in self.cur["gear_extra"].items():
			gear[slug] = copy.deepcopy(g)
		for slug, patch in self.cur.get("item_patch", {}).items():
			table = armor if slug in armor else weapons if slug in weapons else gear
			table[slug].update(copy.deepcopy(patch))
		for slug, g in gear.items():
			for c in g.get("pack", []):
				if c["ref"] not in gear and c["ref"] not in weapons and c["ref"] not in armor:
					self.warn("pack %s: unknown content %s" % (slug, c["ref"]))
		self.out["armor"] = armor
		self.out["weapons"] = weapons
		self.out["gear"] = gear
		self.masteries = masteries

	# -- spells ------------------------------------------------------------------------------------

	def build_spells(self) -> None:
		fw = self.fw
		s5 = {s["index"]: s for s in self.ctx.src("5e-SRD-Spells.json")}
		spells = {}
		for e in self.de.entries("spell"):
			slug = e["id"].split(":")[-1]
			d = e["data"]
			lvl = int(d["level"])
			s = {"name": self.nm(e["name_en"], e["name"]), "level": lvl, "school": fw.slugify(d.get("school", "")),
				"classes": sorted(fw.slugify(c) for c in d.get("classes", [])),
				"ritual": bool(d.get("ritual")), "concentration": bool(d.get("concentration"))}
			if d.get("save"):
				s["save"] = ABILITY_WORDS.get(fw.norm(d["save"]), "")
			src = s5.get(slug, {})
			if src.get("attack_type"):
				s["attack"] = src["attack_type"]
			dice, dtype = "", ""
			b = src.get("damage") or {}
			if b:
				table = b.get("damage_at_slot_level") or b.get("damage_at_character_level") or {}
				dice = table.get(str(lvl)) or (table[sorted(table, key=int)[0]] if table else "")
				dtype = (b.get("damage_type") or {}).get("index", "")
			if d.get("damage_types"):
				if not dice:
					dice = str(d.get("damage") or "")
				if not dtype:
					dtype = fw.slugify(str(d["damage_types"]).split(",")[0])
			if dice and dtype:
				s["damage"] = {"dice": dice.replace(" ", ""), "type": dtype, "scale": "cantrip" if lvl == 0 else "slot"}
			rf = fw.range_ft(src.get("range") or d.get("range"))
			if rf is not None:
				s["range_ft"] = rf
			patch = self.cur.get("spell_patch", {}).get(slug)
			if patch:
				s.update(copy.deepcopy(patch))
			spells[slug] = s
		self.out["spells"] = spells

	# -- classes, subclasses, features -------------------------------------------------------------

	def feature_ids(self, levels: list) -> dict:
		"""(owner, 5e-bits feature index) -> package feature id: slug of the English name; a name used by
		several owners gets '-<owner slug>' (unarmored-defense-barbarian); one owner + one name = one feature."""
		fw = self.fw
		owners: dict = {}
		for l in levels:
			o = ("subclass", l["subclass"]["index"]) if "subclass" in l else ("class", l["class"]["index"])
			for f in l["features"]:
				owners.setdefault(fw.slugify(f["name"]), set()).add(o)
		ids = {}
		for l in levels:
			o = ("subclass", l["subclass"]["index"]) if "subclass" in l else ("class", l["class"]["index"])
			for f in l["features"]:
				s = fw.slugify(f["name"])
				ids[(o, f["index"])] = s if len(owners[s]) == 1 else "%s-%s" % (s, o[1])
		return ids

	def german_feature_names(self, kind: str, slug: str, items: list) -> dict:
		"""items: [(level, feature id, english name)] in English order -> {feature id: German heading}.
		Headings of the German body are matched by level; the curated map (`feature_de`, English name ->
		German) decides first, the rest goes by position."""
		e = self.de.get(kind, slug)
		heads = self.fw.level_headings(e["body_md"] if e else "")
		pref = self.cur["feature_de"]
		out = {}
		by_level: dict = {}
		for lv, h in heads:
			by_level.setdefault(lv, []).append(h)
		todo: dict = {}
		for lv, fid, en in items:
			todo.setdefault(lv, []).append((fid, en))
		for lv, feats in todo.items():
			free = list(by_level.get(lv, []))
			rest = []
			for fid, en in feats:
				want = pref.get(en)
				if want and want in free:
					out[fid] = want
					free.remove(want)
				else:
					rest.append((fid, en))
			for (fid, en), h in zip(rest, free):
				out[fid] = h
			for fid, en in rest[len(free):]:
				self.warn("%s %s: no German heading at level %d for %s" % (kind, slug, lv, en))
		return out

	def build_classes(self) -> None:
		fw = self.fw
		cl5 = {c["index"]: c for c in self.ctx.src("5e-SRD-Classes.json")}
		levels = self.ctx.src("5e-SRD-Levels.json")
		feat5 = {f["index"]: f for f in self.ctx.src("5e-SRD-Features.json")}
		sub5 = {s["index"]: s for s in self.ctx.src("5e-SRD-Subclasses.json")}
		ids = self.feature_ids(levels)
		cur_cls = self.cur["classes"]
		cur_feat = self.cur["features"]
		levels = sorted(levels, key=lambda l: (l["class"]["index"], l.get("subclass", {}).get("index", ""), l["level"]))
		rows_by: dict = {}
		for l in levels:
			o = ("subclass", l["subclass"]["index"]) if "subclass" in l else ("class", l["class"]["index"])
			rows_by.setdefault(o, {})[l["level"]] = l
		classes, subclasses = {}, {}

		def make_feature(owner, fid, f5, lvl, de_name) -> None:
			if fid in self.features:
				return
			kind, slug = owner
			en = f5["name"] if f5 else fid
			if en.startswith("Improved Brutal Strike"):
				en = "Improved Brutal Strike"
			c = cur_feat.get(fid, {})
			feat = {"name": self.nm(c.get("en", en), c.get("de", de_name)), "owner": "%s:%s" % owner, "level": lvl,
				"text_ref": {"kind": kind, "slug": slug}}
			for k in ("kind", "repeat_levels"):
				if k in c:
					feat[k] = copy.deepcopy(c[k])
			if "effects" in c:
				feat["effects"] = copy.deepcopy(c["effects"])
			if not feat.get("effects"):
				body = self.de.get(kind, slug)
				de_text = fw.first_sentence(fw.heading_section(body["body_md"] if body else "", lvl, de_name))
				en_text = fw.first_sentence(f5.get("description", "") if f5 else "")
				if not de_text:
					self.warn("feature %s: no German text" % fid)
				feat["effects"] = [self.note(en_text or en, de_text)]
			self.features[fid] = feat

		for cs in sorted(cl5):
			c5 = cl5[cs]
			cc = cur_cls[cs]
			rows = rows_by[("class", cs)]
			ge = self.de.get("class", cs)
			order, seen = [], set()
			for lv in range(1, 21):
				for f in rows[lv]["features"]:
					fid = ids[(("class", cs), f["index"])]
					if fid not in seen:
						seen.add(fid)
						order.append((lv, fid, feat5.get(f["index"], {}).get("name", f["name"])))
			de_names = self.german_feature_names("class", cs, order)
			first = {fid: lv for lv, fid, en in order}
			for lv, fid, en in order:
				f5 = next((feat5.get(f["index"]) for f in rows[lv]["features"] if ids[(("class", cs), f["index"])] == fid), None)
				make_feature(("class", cs), fid, f5, lv, de_names.get(fid, ""))
			# level rows
			columns = {}
			for key, col in cc.get("column_map", {}).items():
				vals = [rows[lv].get("class_specific", {}).get(key, 0) for lv in range(1, 21)]
				if vals and isinstance(vals[0], dict):  # sneak attack {"dice_count", "dice_value"}
					vals = ["%dd%d" % (v["dice_count"], v["dice_value"]) for v in vals]
				columns[col] = vals
			for col, vals in cc.get("columns_extra", {}).items():
				columns[col] = list(vals)
			for col, vals in cc.get("columns_fix", {}).items():
				columns[col] = list(vals)
			out_rows = []
			asi = []
			for lv in range(1, 21):
				r = rows[lv]
				fids = []
				for f in r["features"]:
					fid = ids[(("class", cs), f["index"])]
					if fid.endswith(CASTERS_SUBCLASS_PLACEHOLDER) and first[fid] != lv:
						continue  # later subclass levels: the subclass's own features follow
					if fid not in fids:
						fids.append(fid)
					if fid.startswith("ability-score-improvement"):
						asi.append(lv)
				row = {"f": fids}
				sc = r.get("spellcasting")
				if sc and cc.get("cast"):
					row["c"] = int(sc.get("cantrips_known", 0))
					row["p"] = int(sc.get("prepared_spells", 0))
					slots = [int(sc.get("spell_slots_level_%d" % i, 0)) for i in range(1, 10)]
					while slots and slots[-1] == 0:
						slots.pop()
					row["s"] = slots
				if columns:
					row["x"] = {col: vals[lv - 1] for col, vals in columns.items()}
				out_rows.append(row)
			for i, fix in cc.get("rows_fix", {}).items():
				out_rows[int(i) - 1].update(copy.deepcopy(fix))
			for col, vals in cc.get("columns_fix", {}).items():
				for i, row in enumerate(out_rows):
					row.setdefault("x", {})[col] = vals[i]
			if "cantrips_fix" in cc:
				for i, row in enumerate(out_rows):
					row["c"] = cc["cantrips_fix"][i]
			profs = [p["index"] for p in c5["proficiencies"]]
			armor = []
			for p in profs:
				armor += {"light-armor": ["light"], "medium-armor": ["medium"], "heavy-armor": ["heavy"],
					"all-armor": ["light", "medium", "heavy"], "shields": ["shield"]}.get(p, [])
			weapons = [{"simple-weapons": "simple", "martial-weapons": "martial"}[p] for p in profs if p in ("simple-weapons", "martial-weapons")]
			skills = []
			for pc in c5["proficiency_choices"]:
				opts = [o["item"]["index"] for o in pc["from"].get("options", []) if o.get("option_type") == "reference"]
				if opts and all(o.startswith("skill-") for o in opts):
					skills = {"n": int(pc["choose"]), "from": [o[6:] for o in opts]}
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
				elif i.startswith("tool-"):
					gain["tools"].append(i[5:])
			if cc.get("mc_choose"):
				gain["choose"] = copy.deepcopy(cc["mc_choose"])
			gain = {k: v for k, v in gain.items() if v}
			cls = {"name": self.nm(c5["name"], ge["name"] if ge else ""), "hd": int(c5["hit_die"]),
				"primary": cc["primary"], "saves": [s["index"] for s in c5["saving_throws"]],
				"skills": skills, "armor": armor, "weapons": weapons,
				"weapon_items": cc.get("weapon_items", []),
				"tools": [p[5:] if p.startswith("tool-") else p for p in profs if p.startswith("tool-") or p in ("herbalism-kit",)],
				"mc": {"req": req, "gain": gain}, "subclass_level": 3, "asi": asi, "boon": 19,
				"subclasses": sorted(s["index"] for s in c5["subclasses"]),
				"equip": copy.deepcopy(cc["equip"]), "levels": out_rows, "columns": columns}
			if cc.get("tool_choice"):
				cls["tool_choice"] = copy.deepcopy(cc["tool_choice"])
			if cc.get("cast"):
				cast = copy.deepcopy(cc["cast"])
				cast["ability"] = c5["spellcasting"]["spellcasting_ability"]["index"]
				cast.setdefault("list", cs)
				cls["cast"] = cast
			for k in ("female",):
				if k in cc:
					cls[k] = cc[k]
			classes[cs] = cls
		# subclasses
		cur_sub = self.cur["subclasses"]
		for ss in sorted(sub5):
			s5 = sub5[ss]
			cs = s5["class"]["index"]
			rows = rows_by.get(("subclass", ss), {})
			ge = self.de.get("subclass", ss)
			order, seen = [], set()
			feats_by_level: dict = {}
			for lv in sorted(rows):
				for f in rows[lv]["features"]:
					fid = ids[(("subclass", ss), f["index"])]
					if fid not in seen:
						seen.add(fid)
						order.append((lv, fid, f["name"]))
						feats_by_level.setdefault(str(lv), []).append(fid)
			de_names = self.german_feature_names("subclass", ss, order)
			for lv, fid, en in order:
				f5 = next((feat5.get(f["index"]) for f in rows[lv]["features"] if ids[(("subclass", ss), f["index"])] == fid), None)
				make_feature(("subclass", ss), fid, f5, lv, de_names.get(fid, ""))
			sc = {"name": self.nm(s5["name"], ge["name"] if ge else ""), "class": cs, "features": feats_by_level}
			sc.update(copy.deepcopy(cur_sub.get(ss, {})))
			subclasses[ss] = sc
		self.out["classes"] = classes
		self.out["subclasses"] = subclasses

	# -- species, backgrounds, feats (curated, names checked against the German package) -----------

	def build_species(self) -> None:
		fw = self.fw
		tr5 = {fw.norm(t["name"]): t.get("description", "") for t in self.ctx.src("5e-SRD-Traits.json")}
		species = {}
		for sp, s in sorted(self.cur["species"].items()):
			e = self.de.get("species", sp)
			body = e["body_md"] if e else ""
			out = copy.deepcopy({k: v for k, v in s.items() if k not in ("traits", "en")})
			out["name"] = self.nm(s["en"], e["name"] if e else "")
			out["traits"] = []
			for t in s.get("traits", []):
				tid = t["id"]
				if "## " + t["de"] not in body:
					self.warn("species %s: German heading '## %s' not found" % (sp, t["de"]))
				sec = fw.plain_section(body, t["de"])
				self.features[tid] = {"name": self.nm(t["en"], t["de"]), "owner": "species:" + sp, "level": 1,
					"text_ref": {"kind": "species", "slug": sp},
					"effects": [self.note(t.get("note_en") or fw.first_sentence(self.trait_text(tr5, t["en"], s)) or t["en"], fw.first_sentence(sec) or t["de"])]}
				out["traits"].append(tid)
			for ln, l in out.get("lineages", {}).items():
				l["name"] = self.nm(l.pop("en"), l.pop("de"))
			species[sp] = out
		self.out["species"] = species

	def trait_text(self, tr5: dict, en: str, species: dict) -> str:
		"""English trait text from 5e-SRD-Traits: exact name, else 'Darkvision (120 ft.)' / 'Breath Weapon: Acid' style names."""
		fw = self.fw
		key = fw.norm(en)
		if key in tr5:
			return tr5[key]
		if key == "darkvision":
			return tr5.get("darkvision (%d ft.)" % int(species.get("darkvision", 60)), "")
		for name in sorted(tr5):
			if name.startswith(key + ":") or name.startswith(key + " ("):
				return tr5[name]
		return ""

	def build_backgrounds(self) -> None:
		bgs = {}
		for bs, b in sorted(self.cur["backgrounds"].items()):
			e = self.de.get("background", bs)
			out = copy.deepcopy({k: v for k, v in b.items() if k != "en"})
			out["name"] = self.nm(b["en"], e["name"] if e else "")
			bgs[bs] = out
		self.out["backgrounds"] = bgs

	def build_feats(self) -> None:
		feats = {}
		for fs, f in sorted(self.cur["feats"].items()):
			e = self.de.get("feat", fs)
			out = copy.deepcopy({k: v for k, v in f.items() if k != "en"})
			out["name"] = self.nm(f["en"], e["name"] if e else "")
			feats[fs] = out
		self.out["feats"] = feats

	# -- magic items -------------------------------------------------------------------------------

	def build_magic_items(self) -> None:
		fw = self.fw
		mi5 = {m["index"]: m for m in self.ctx.src("5e-SRD-Magic-Items.json")}
		fams = self.cur["magic_item_families"]
		effects = self.cur["magic_item_effects"]
		item_by_de = {fw.norm(e["name"]): e["id"].split(":")[-1] for e in self.de.entries("item")}
		item_by_de.update({fw.norm(k): v for k, v in self.cur.get("base_de_alias", {}).items()})
		classes = set(self.out["classes"])
		out = {}

		de_class = {c: fw.norm(self.out["classes"][c]["name"]["de"]) for c in classes}

		def attune_by(detail: str) -> list:
			"""'Requires Attunement by a Cleric, Druid, or Paladin' / 'Erfordert Einstimmung durch einen Magier'."""
			t = fw.norm(detail)
			if "by a" not in t and "durch" not in t:
				return []
			res = set()
			if "spellcaster" in t or "zauberwirker" in t:
				res.add("spellcaster")
			for c in classes:
				if re.search(r"\b%s\b" % c, t) or re.search(r"\b%s(en|n)?\b" % re.escape(de_class[c]), t):
					res.add(c)
			if "dwarf" in t or "zwerg" in t:
				res.add("species:dwarf")
			return sorted(res)

		def subst_plus(effs: list, plus: int) -> list:
			res = copy.deepcopy(effs)
			for e in res:
				for k in ("value", "max", "n"):
					if e.get(k) == "@plus":
						e[k] = plus
			return res

		for e in self.de.entries("magic_item"):
			slug = e["id"].split(":")[-1]
			d = e["data"]
			m = {"name": self.nm(e["name_en"], e["name"]), "attune": bool(d.get("attunement")),
				"category": fw.slugify(d.get("category", "")), "rarity": fw.slugify(d.get("rarity", ""))}
			detail = str(d.get("attunement_detail", ""))
			if not detail:  # some variants only carry the German facts row "Einstimmung"
				detail = next((str(f[1]) for f in d.get("facts", []) if isinstance(f, list) and len(f) == 2 and f[0] == "Einstimmung"), "")
			ab = attune_by(detail)
			if ab:
				m["attune_by"] = ab
			fam = d.get("variant_of")
			if fam:
				f = fams.get(fam)
				if f is None:
					self.warn("magic item family %r not curated" % fam)
					f = {"slug": fw.slugify(fam), "de": fam}
				m["variant_of"] = f["slug"]
				de_name = e["name"]
				mm = re.match(r"^(.*)\s\+(\d)$", de_name)
				base_de = ""
				if mm:
					m["plus"] = [int(mm.group(2))]
					base_de = mm.group(1)
				else:
					mm = re.match(r"^.*\((.+)\)$", de_name)
					if mm:
						base_de = mm.group(1)
				base = item_by_de.get(fw.norm(base_de), "") if base_de else ""
				if base:
					m["base"] = base
				elif f.get("base"):
					m["base"] = f["base"]
				effs = effects.get(slug) or effects.get(f["slug"])
				if effs:
					m["effects"] = subst_plus(effs, m["plus"][0]) if m.get("plus") else copy.deepcopy(effs)
			else:
				if slug in effects:
					m["effects"] = copy.deepcopy(effects[slug])
			for k, v in self.cur.get("magic_item_patch", {}).get(slug, {}).items():
				m[k] = copy.deepcopy(v)
			out[slug] = m
		# SRD magic items the German package files as plain items (potions, scrolls, the ioun stone)
		for slug in self.cur.get("magic_items_from_items", []):
			e = self.de.get("item", slug)
			if e is None:
				self.warn("magic item %s missing in the German items" % slug)
				continue
			d = e["data"]
			m = {"name": self.nm(e["name_en"], e["name"]), "attune": "Einstimmung" in str(d.get("kind_line", "")),
				"category": fw.slugify(d.get("category", "")), "rarity": "varies"}
			if slug in effects:
				m["effects"] = copy.deepcopy(effects[slug])
			out[slug] = m
		# family parents (e.g. weapon-1-2-or-3) with their variants
		for fam, f in sorted(fams.items()):
			slug = f["slug"]
			variants = sorted(s for s, m in out.items() if m.get("variant_of") == slug)
			if not variants:
				self.warn("magic item family %s without variants" % slug)
				continue
			first = out[variants[0]]
			parent = out.get(slug) or {"name": self.nm(f["en"], f["de"]), "attune": first["attune"],
				"category": first["category"], "rarity": f.get("rarity", "varies")}
			if first.get("attune_by") and "attune_by" not in parent:
				parent["attune_by"] = first["attune_by"]
			for v in variants:
				if parent.get("attune_by") and "attune_by" not in out[v]:
					out[v]["attune_by"] = list(parent["attune_by"])
			if f.get("base"):
				parent["base"] = f["base"]
			if f.get("plus"):
				parent["plus"] = list(f["plus"])
			parent["variants"] = variants
			if slug in effects:
				parent["effects"] = copy.deepcopy(effects[slug])
			out[slug] = parent
		for slug in effects:
			if slug not in out:
				self.warn("magic item effects for unknown item %s" % slug)
		same = self.cur.get("magic_item_5e_alias", {})
		missing5 = sorted(i for i in mi5 if i not in out and same.get(i) not in out)
		if missing5:
			self.warn("5e-bits magic items not in the German package (kept out): %s" % ", ".join(missing5))
		self.out["magic_items"] = out

	# -- core, lists, aliases ----------------------------------------------------------------------

	def build_core(self) -> None:
		c = copy.deepcopy(self.cur["core"])
		names = c.setdefault("names", {})
		names["mastery"] = {fw_s: self.fw.name(en, de) for fw_s, (en, de) in sorted(self.masteries.items())}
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
		feats = self.out["feats"]
		for cat in ("origin", "general", "fighting_style", "epic_boon"):
			lists["%s_feats" % cat] = sorted(s for s, f in feats.items() if f["category"] == cat)
		lists["fighting_style_feats"] = sorted(s for s, f in feats.items() if f["category"] == "fighting_style")
		sp = self.out["spells"]
		for cls in self.out["classes"]:
			lst = sorted(s for s, x in sp.items() if cls in x["classes"])
			if lst:
				lists["%s_spells" % cls] = lst
		lists["magical_secrets"] = sorted(s for s, x in sp.items() if set(x["classes"]) & {"bard", "cleric", "druid", "wizard"})
		lists["magic_initiate_spells"] = sorted(s for s, x in sp.items() if x["level"] <= 1 and set(x["classes"]) & {"cleric", "druid", "wizard"})
		lists["all_cantrips"] = sorted(s for s, x in sp.items() if x["classes"] and x["level"] == 0)
		lists["ritual_spells_1"] = sorted(s for s, x in sp.items() if x["classes"] and x["level"] == 1 and x["ritual"])
		for lid, vals in self.opts.get("lists", {}).items():
			lists[lid] = list(vals)
		lists["damage_types"] = sorted(self.out["core"]["names"]["damage"])
		lists["holy_symbols"] = sorted(s for s, g in self.out["gear"].items() if g.get("variant_of") == "holy-symbol")
		lists["druidic_foci"] = sorted(s for s, g in self.out["gear"].items() if g.get("variant_of") == "druidic-focus")
		lists["arcane_foci"] = sorted(s for s, g in self.out["gear"].items() if g.get("variant_of") == "arcane-focus")
		self.out["lists"] = {k: v for k, v in sorted(lists.items())}

	def expand_list_refs(self) -> None:
		"""`"refs": "@list:<id>"` in spell_list_extra effects becomes the list's spell slugs."""
		for f in self.features.values():
			for e in f.get("effects", []):
				refs = e.get("refs")
				if isinstance(refs, str) and refs.startswith("@list:"):
					e["refs"] = list(self.out["lists"][refs[6:]])

	def link_options(self) -> None:
		"""Option features (kind "option", e.g. divine-order-protector) get `option_of`: the feature whose
		`choose kind:"feature"` offers them. Their text is a paragraph inside the parent's section, so the
		app resolves it through the parent's '### Stufe N: <Name>' heading."""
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

	def add_options(self) -> None:
		"""The option lists of options-2024.json: one option feature per entry (kind "option", no compendium text_ref – the
		German package has no texts for them, so the short texts travel in their `note`), and per group one choice point
		for each class level at which the group's class column grows (id <group>:<level>, n = the increase)."""
		for oid, o in sorted(self.opts.get("options", {}).items()):
			if oid in self.features:
				self.warn("option %s already exists" % oid)
			feat = copy.deepcopy(o)
			feat["name"] = self.fw.name(feat.pop("en"), feat.pop("de"))
			feat["kind"] = "option"
			self.features[oid] = feat
			for k in ("feature",):
				ref = (feat.get("prereq") or {}).get(k)
				if ref and ref not in self.opts["options"] and ref not in self.features:
					self.warn("option %s: unknown prerequisite feature %s" % (oid, ref))
		for lid, vals in self.opts.get("lists", {}).items():
			for v in vals:
				if v not in self.features:
					self.warn("list %s: unknown option %s" % (lid, v))
		for fid, g in sorted(self.opts.get("groups", {}).items()):
			f = self.features.get(fid)
			cls = self.out["classes"].get(g["class"], {})
			col = cls.get("columns", {}).get(g["column"])
			if f is None or not col:
				self.warn("option group %s: feature or column %s.%s missing" % (fid, g["class"], g["column"]))
				continue
			effects = [e for e in f.get("effects", []) if e.get("op") != "choose"]
			prev, total = 0, 0
			for lv, v in enumerate(col, 1):
				if int(v) > prev:
					e = {"op": "choose", "id": "%s:%d" % (g["group"], lv), "kind": "feature", "n": int(v) - prev, "level": lv,
						"from": g["from"], "group": g["group"]}
					if g.get("replace"):
						e["replace"] = g["replace"]
					effects.append(e)
					total += int(v) - prev
				prev = int(v)
			if total != int(col[-1]):
				self.warn("option group %s: %d choices, the column ends at %s" % (fid, total, col[-1]))
			f["effects"] = effects

	def check_refs(self) -> None:
		"""Cross-checks the generator can do better than the schema: German names and headings."""
		fw = self.fw
		for fid, f in sorted(self.features.items()):
			if not f["name"].get("de"):
				self.warn("feature %s without German name" % fid)
			tr = f.get("text_ref")
			if not tr:
				continue
			e = self.de.get(tr["kind"], tr["slug"])
			body = e["body_md"] if e else ""
			if f.get("kind") == "option":
				p = self.features.get(f.get("option_of", ""))
				if p is None:
					self.warn("option feature %s without parent" % fid)
					continue
				sec = fw.heading_section(body, p["level"], p["name"]["de"])
				if f["name"]["de"] not in sec:
					self.warn("option feature %s: '%s' not in the section of %s" % (fid, f["name"]["de"], p["name"]["de"]))
			elif tr["kind"] in ("class", "subclass"):
				if not fw.heading_section(body, f["level"], f["name"]["de"]) and not re.search(
						r"^###\s+(?:Stufe|Level)\s+%d:\s*%s\s*$" % (f["level"], re.escape(f["name"]["de"])), body, re.M):
					self.warn("feature %s: no heading '### Stufe %d: %s'" % (fid, f["level"], f["name"]["de"]))
			elif not re.search(r"^#+\s+%s\s*$" % re.escape(f["name"]["de"]), body, re.M):
				self.warn("trait %s: no heading '%s'" % (fid, f["name"]["de"]))

	def cross_check_inputs(self) -> None:
		"""The curated species, backgrounds, feats, skills and weapon masteries must cover exactly what the 5e-bits
		SRD 5.2.1 files list (a refetch that adds or renames something shows up here as a warning)."""
		def same(label: str, have, want) -> None:
			have, want = set(have), set(want)
			if have != want:
				self.warn("%s differ from the 5e-bits input: missing %s, extra %s" % (label, sorted(want - have), sorted(have - want)))
		src = self.ctx.src
		same("feats", self.out["feats"], [f["index"] for f in src("5e-SRD-Feats.json")])
		same("backgrounds", self.out["backgrounds"], [b["index"] for b in src("5e-SRD-Backgrounds.json")])
		same("species", self.out["species"], [s["index"] for s in src("5e-SRD-Species.json")])
		subs: dict = {}
		for s in src("5e-SRD-Subspecies.json"):
			subs[s["species"]["index"]] = subs.get(s["species"]["index"], 0) + 1
		for sp, s in sorted(self.out["species"].items()):
			if len(s.get("lineages", {})) != subs.get(sp, 0):
				self.warn("species %s: %d lineages, the input has %d" % (sp, len(s.get("lineages", {})), subs.get(sp, 0)))
		same("weapon masteries", {w["mastery"] for w in self.out["weapons"].values() if w.get("mastery")},
			[m["index"] for m in src("5e-SRD-Weapon-Mastery-Properties.json")])
		same("skills", self.out["core"]["skills"],
			[p["index"][6:] for p in src("5e-SRD-Proficiencies.json") if p["index"].startswith("skill-")])

	def run(self) -> dict:
		cur = self.cur
		self.build_items()
		self.build_spells()
		self.build_feats()
		self.build_classes()
		self.build_species()
		self.build_backgrounds()
		self.build_magic_items()
		self.build_core()
		self.build_lists()
		for fid, f in cur.get("features_extra", {}).items():
			feat = copy.deepcopy(f)
			feat["name"] = self.fw.name(feat.pop("en"), feat.pop("de"))
			self.features[fid] = feat
		self.add_options()
		self.out["features"] = self.features
		self.expand_list_refs()
		self.link_options()
		self.check_refs()
		self.cross_check_inputs()
		attribution = SRD_LINE + " " + self.de.attribution + " " + TOOLING_LINE
		self.out.update({
			"id": "dnd5e-2024", "version": cur["version"], "edition": "2024", "system": "dnd5e-2024",
			"title": {"en": "5E 2024 (SRD 5.2.1)", "de": "5E 2024 (SRD 5.2.1)"},
			"license": "CC-BY-4.0", "license_url": "https://creativecommons.org/licenses/by/4.0/legalcode",
			"attribution": attribution,
			"aliases": copy.deepcopy(cur["aliases"]),
			"fixes": {"note": "Documented data bugs of the inputs that this file corrects.", "items": self.fixes},
		})
		return self.out


def build(ctx) -> dict:
	return Builder(ctx).run()
