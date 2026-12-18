#!/usr/bin/env python3
"""Python port of the RulesSchema rules (design 3.2 / 2.5) for the generator.

    python3 -I tools/rules/rules_check.py official-packages/rules-dnd5e-2024.json

`check(data, size_bytes) -> [error strings]` (English, empty = valid). The GDScript RulesSchema in
rules/rules_schema.gd is the authority inside the app; this port keeps the generator from writing a file
the app would refuse: format gate, limits, effect op whitelist, bonus targets, `when` gates, the closed
value-spec grammar with the PRE-DERIVE namespace, and every internal reference.
"""

from __future__ import annotations

import json
import re
import sys

FORMAT = "table-imp-rules"
FORMAT_VERSION = 2
MAX_BYTES = 2 * 1024 * 1024
LIMITS = {"classes": 64, "subclasses": 256, "features": 2000, "species": 128, "backgrounds": 256, "feats": 512,
	"spells": 1000, "magic_items": 1500, "gear": 1000}
NAME_MAX = 80

ABILITIES = ("str", "dex", "con", "int", "wis", "cha")
EFFECT_OPS = ("prof", "choose", "expertise", "half_prof", "asi", "set_score", "ac_formula", "bonus", "set_min", "speed",
	"resource", "spell", "spell_list_extra", "resist", "immune", "cond_immune", "mastery", "situational", "rest_grant", "note", "flag")
PROF_KINDS = ("skill", "save", "armor", "weapon", "tool", "language")
CHOOSE_KINDS = ("skill", "save", "armor", "weapon", "tool", "language", "expertise", "feat", "spell", "ability", "feature", "damage")
WHEN_GATES = ("armor", "no_armor", "no_shield", "shield", "no_heavy_armor", "this_worn", "one_handed_melee", "ranged")
RESETS = ("short", "short_one", "long")
# optional keys of option lists (RulesSchema.CHOICE_REPLACE / KNOWN_FILTERS): a choice point that may be swapped on a
# level-up, and the "known cantrip" filter of a prerequisite or of a spell choice that only targets a known spell
CHOICE_REPLACE = ("level_up",)
KNOWN_FILTERS = ("damage", "attack")
# spell damage scaling: cantrip (more dice at character levels 5/11/17), slot (higher slots), beams (a cantrip that makes
# more separate attacks at 5/11/17, each with the base dice: Eldritch Blast)
DAMAGE_SCALES = ("cantrip", "slot", "beams")
FLAGS = ("ignore_armor_str",)
HALF_PROF_TARGETS = ("checks_unproficient", "skills_unproficient")
SWAP_MODES = ("level_up_one", "long_rest_one", "long_rest_any", "never")
CAST_TYPES = ("full", "half", "third", "pact")
SPEED_MODES = ("walk", "climb", "swim", "fly", "burrow")
SET_MIN_TARGETS = ("darkvision_ft", "speed", "speed.walk", "speed.climb", "speed.swim", "speed.fly", "speed.burrow", "ac")
ITEM_BASES = ("weapon", "armor", "shield", "ammunition")

VALUE_REF_RE = re.compile(r"^@(pb|level|caster_level|plus|(mod|score)\.(str|dex|con|int|wis|cha)|class\.[a-z0-9-]+|class_col\.[a-z0-9-]+\.[a-z0-9_]+)$")
SLUG_RE = re.compile(r"^[a-z0-9][a-z0-9-]*$")


def bonus_targets(skills) -> set:
	t = {"ac", "init", "speed", "hp_per_level", "hp_flat", "save.all", "check.all", "spell_dc", "spell_attack", "darkvision_ft",
		"carry_mult", "attack.self", "damage.self", "attack.weapon", "damage.weapon", "attack.melee", "attack.ranged",
		"damage.melee", "damage.ranged"}
	for m in SPEED_MODES:
		t.add("speed." + m)
	for a in ABILITIES:
		t.add("save." + a)
		t.add("check." + a)
	for s in skills:
		t.add("skill." + s)
		t.add("passive." + s)
	return t


class Checker:
	def __init__(self, data: dict):
		self.d = data
		self.errors: list = []
		core = data.get("core", {}) if isinstance(data.get("core"), dict) else {}
		self.skills = list((core.get("skills") or {}).keys())
		self.targets = bonus_targets(self.skills)
		self.sit_targets = self.targets | {"attack", "death", "save", "check"}
		self.lists = data.get("lists", {}) if isinstance(data.get("lists"), dict) else {}
		self.classes = data.get("classes", {}) if isinstance(data.get("classes"), dict) else {}

	def err(self, where: str, msg: str) -> None:
		self.errors.append("%s: %s" % (where, msg))

	# -- value specs ---------------------------------------------------------------------------

	def value_spec(self, v, where: str, item: bool = False, allow_walk: bool = False) -> None:
		if isinstance(v, bool):
			self.err(where, "value spec must not be a bool")
			return
		if isinstance(v, (int, float)):
			return
		if isinstance(v, str):
			if allow_walk and v == "=walk":
				return
			self.value_ref(v, where, item)
			return
		if isinstance(v, dict):
			if "ref" not in v:
				self.err(where, "value spec object needs ref")
				return
			for k in v:
				if k not in ("ref", "mul", "div", "add", "min", "max"):
					self.err(where, "unknown value spec key " + k)
			self.value_ref(v["ref"], where, item)
			for k in ("mul", "div", "add", "min", "max"):
				if k in v and v[k] is not None and (isinstance(v[k], bool) or not isinstance(v[k], (int, float))):
					self.err(where, "value spec %s must be a number" % k)
			if v.get("div") == 0:
				self.err(where, "value spec div 0")
			return
		self.err(where, "bad value spec %r" % (v,))

	def value_ref(self, s, where: str, item: bool) -> None:
		if not isinstance(s, str) or not VALUE_REF_RE.match(s):
			self.err(where, "value spec %r is outside the pre-derive namespace" % (s,))
			return
		if s == "@plus" and not item:
			self.err(where, "@plus is only allowed in magic item effects")
		if s.startswith("@class.") or s.startswith("@class_col."):
			parts = s.split(".")
			cls = parts[1]
			if cls not in self.classes:
				self.err(where, "value spec %s: unknown class" % s)
			elif s.startswith("@class_col."):
				cols = self.classes[cls].get("columns", {})
				if parts[2] not in cols:
					self.err(where, "value spec %s: unknown class column" % s)
				elif not all(isinstance(x, (int, float)) and not isinstance(x, bool) for x in cols[parts[2]]):
					self.err(where, "value spec %s: column is not numeric" % s)

	# -- effects -------------------------------------------------------------------------------

	def from_ok(self, frm, where: str) -> None:
		if isinstance(frm, str):
			if frm not in self.lists and frm not in ("skills", "abilities", "standard_languages", "rare_languages", "languages"):
				self.err(where, "unknown list " + frm)
		elif isinstance(frm, list):
			for x in frm:
				if not isinstance(x, str):
					self.err(where, "choose from entries must be strings")
		else:
			self.err(where, "choose needs from (array or list id)")

	def text_ok(self, t, where: str) -> None:
		if not isinstance(t, dict) or not isinstance(t.get("en"), str) or not t.get("en"):
			self.err(where, "text needs {en, de}")

	def effects(self, effs, where: str, item: bool = False) -> None:
		if not isinstance(effs, list):
			self.err(where, "effects must be an array")
			return
		for i, e in enumerate(effs):
			w = "%s.effects[%d]" % (where, i)
			if not isinstance(e, dict):
				self.err(w, "effect must be an object")
				continue
			op = e.get("op")
			if op not in EFFECT_OPS:
				self.err(w, "unknown op %r" % (op,))
				continue
			when = e.get("when")
			if when is not None:
				if not isinstance(when, list):
					self.err(w, "when must be an array")
				else:
					for g in when:
						if g not in WHEN_GATES:
							self.err(w, "unknown when gate %r" % (g,))
			if op == "prof":
				if e.get("kind") not in PROF_KINDS or not isinstance(e.get("key"), str):
					self.err(w, "prof needs kind + key")
			elif op == "choose":
				if not isinstance(e.get("id"), str) or not e.get("id"):
					self.err(w, "choose needs id")
				if e.get("kind") not in CHOOSE_KINDS:
					self.err(w, "unknown choose kind %r" % (e.get("kind"),))
				if not isinstance(e.get("n"), int) or e.get("n") < 1:
					self.err(w, "choose needs n >= 1")
				self.from_ok(e.get("from"), w)
				if "group" in e and (not isinstance(e["group"], str) or not e["group"]):
					self.err(w, "choose group must be a text")
				if "replace" in e and e["replace"] not in CHOICE_REPLACE:
					self.err(w, "choose replace must be one of %s" % ", ".join(CHOICE_REPLACE))
				if "grant" in e and not isinstance(e["grant"], bool):
					self.err(w, "choose grant must be true or false")
				if "known" in e and e["known"] not in KNOWN_FILTERS:
					self.err(w, "choose known must be one of %s" % ", ".join(KNOWN_FILTERS))
				if "range_min" in e and (not isinstance(e["range_min"], int) or isinstance(e["range_min"], bool) or e["range_min"] < 0):
					self.err(w, "choose range_min must be a whole number of feet (0 or more)")
			elif op == "expertise":
				if not isinstance(e.get("key"), str):
					self.err(w, "expertise needs key")
			elif op == "half_prof":
				if e.get("target") not in HALF_PROF_TARGETS:
					self.err(w, "half_prof target")
				if "abilities" in e and (not isinstance(e["abilities"], list) or any(a not in ABILITIES for a in e["abilities"])):
					self.err(w, "half_prof abilities")
				if e.get("round", "down") not in ("down", "up"):
					self.err(w, "half_prof round")
			elif op == "flag":
				if e.get("key") not in FLAGS:
					self.err(w, "unknown flag %r" % (e.get("key"),))
			elif op == "asi":
				inc, ch = e.get("inc"), e.get("choose")
				if inc is None and ch is None:
					self.err(w, "asi needs inc or choose")
				if inc is not None and (not isinstance(inc, dict) or any(k not in ABILITIES for k in inc)):
					self.err(w, "asi inc keys must be abilities")
				if ch is not None:
					if not isinstance(ch, dict) or not isinstance(ch.get("n"), int):
						self.err(w, "asi choose needs n")
					else:
						for a in ch.get("from", ABILITIES):
							if a not in ABILITIES:
								self.err(w, "asi choose from must be abilities")
			elif op == "set_score":
				if e.get("ability") not in ABILITIES:
					self.err(w, "set_score needs ability")
				self.value_spec(e.get("value"), w, item)
			elif op == "ac_formula":
				if not isinstance(e.get("base"), (int, float)):
					self.err(w, "ac_formula needs base")
				for a in e.get("add", []):
					if a not in ABILITIES:
						self.err(w, "ac_formula add must be abilities")
			elif op == "bonus":
				if e.get("target") not in self.targets:
					self.err(w, "unknown bonus target %r" % (e.get("target"),))
				self.value_spec(e.get("value"), w, item)
				if str(e.get("target", "")).endswith(".self") and not item:
					self.err(w, "attack.self / damage.self only in item effects")
			elif op == "set_min":
				if e.get("target") not in SET_MIN_TARGETS:
					self.err(w, "unknown set_min target %r" % (e.get("target"),))
				self.value_spec(e.get("value"), w, item)
			elif op == "speed":
				if e.get("mode") not in SPEED_MODES:
					self.err(w, "unknown speed mode")
				self.value_spec(e.get("value"), w, item, allow_walk=True)
			elif op == "resource":
				if not isinstance(e.get("id"), str) or not e.get("id"):
					self.err(w, "resource needs id")
				if e.get("reset") not in RESETS:
					self.err(w, "resource reset must be short, short_one or long")
				self.value_spec(e.get("max"), w, item)
				if "min" in e:
					self.value_spec(e.get("min"), w, item)
			elif op == "spell":
				ref = e.get("ref")
				if ref not in self.d.get("spells", {}):
					self.err(w, "unknown spell %r" % (ref,))
				ab = e.get("ability")
				if ab is not None and ab not in ABILITIES and not (isinstance(ab, str) and ab.startswith("choice:")):
					self.err(w, "spell ability")
			elif op == "spell_list_extra":
				if e.get("class") not in self.classes:
					self.err(w, "spell_list_extra unknown class")
				for r in e.get("refs", []):
					if r not in self.d.get("spells", {}):
						self.err(w, "spell_list_extra unknown spell %r" % (r,))
			elif op in ("resist", "immune", "cond_immune"):
				if not isinstance(e.get("key"), str):
					self.err(w, op + " needs key")
			elif op == "mastery":
				self.value_spec(e.get("n"), w, item)
			elif op == "situational":
				if e.get("target") not in self.sit_targets:
					self.err(w, "unknown situational target %r" % (e.get("target"),))
				self.text_ok(e.get("text"), w)
				if e.get("adv", "") not in ("adv", "dis", ""):
					self.err(w, "situational adv")
			elif op == "rest_grant":
				if e.get("what") not in ("inspiration",) or e.get("on") not in ("long_rest", "short_rest"):
					self.err(w, "rest_grant what/on")
			elif op == "note":
				self.text_ok(e.get("text"), w)
				if "spell_mod" in e:
					sm = e["spell_mod"]
					if not isinstance(sm, dict) or not isinstance(sm.get("ref"), str) or not sm.get("ref"):
						self.err(w, "spell_mod needs a ref")
					else:
						r = sm["ref"]
						if not r.startswith("choice:") and r not in self.d.get("spells", {}):
							self.err(w, "spell_mod: unknown spell %r" % (r,))
						for k in sm:
							if k not in ("ref", "damage"):
								self.err(w, "spell_mod: unknown key %r" % (k,))
						if "damage" in sm:
							self.value_spec(sm["damage"], w, item)

	def prereq(self, pre, where: str) -> None:
		"""The prerequisite of an option feature: {level, feature, spell, cantrip} (RulesSchema.prereq_errors)."""
		if not isinstance(pre, dict):
			self.err(where, "prereq must be an object")
			return
		for k, v in pre.items():
			if k == "level":
				if not isinstance(v, int) or isinstance(v, bool) or v < 1 or v > 20:
					self.err(where, "prereq level must be 1..20")
			elif k == "feature":
				if v not in self.d.get("features", {}):
					self.err(where, "prereq: unknown feature %r" % (v,))
			elif k == "spell":
				if v not in self.d.get("spells", {}):
					self.err(where, "prereq: unknown spell %r" % (v,))
			elif k == "cantrip":
				if v not in KNOWN_FILTERS:
					self.err(where, "prereq cantrip must be one of %s" % ", ".join(KNOWN_FILTERS))
			else:
				self.err(where, "prereq: unknown key %r" % (k,))

	# -- tables --------------------------------------------------------------------------------

	def names(self, table: str) -> None:
		for slug, entry in (self.d.get(table) or {}).items():
			if not SLUG_RE.match(slug):
				self.err("%s.%s" % (table, slug), "bad slug")
			if not isinstance(entry, dict):
				self.err("%s.%s" % (table, slug), "entry must be an object")
				continue
			n = entry.get("name")
			if n is None:
				continue
			if not isinstance(n, dict) or not n.get("en"):
				self.err("%s.%s" % (table, slug), "name needs en")
				continue
			for lang, s in n.items():
				if len(str(s)) > NAME_MAX:
					self.err("%s.%s" % (table, slug), "name.%s longer than %d" % (lang, NAME_MAX))

	def equip_item(self, it, where: str, choice_ids: set) -> None:
		if "ref" in it:
			ref = it["ref"]
			if ref not in self.d.get("armor", {}) and ref not in self.d.get("weapons", {}) and ref not in self.d.get("gear", {}):
				self.err(where, "unknown equipment ref %r" % (ref,))
		elif "pick" in it:
			if "from" in it:
				self.from_ok(it["from"], where)
			elif "same_as" not in it:
				self.err(where, "pick needs from or same_as")
		else:
			self.err(where, "equipment item needs ref or pick")

	def equip(self, eq, where: str) -> None:
		if not isinstance(eq, dict) or ("options" not in eq and "groups" not in eq):
			self.err(where, "equip needs options or groups")
			return
		for o in eq.get("options", []):
			for j, it in enumerate(o.get("items", [])):
				self.equip_item(it, "%s.options.%s[%d]" % (where, o.get("id"), j), set())
			if not isinstance(o.get("gp", 0), (int, float)):
				self.err(where, "option gp must be a number")
		for g in eq.get("groups", []):
			for alt in g.get("from", []):
				for j, it in enumerate(alt):
					self.equip_item(it, "%s.groups.%s[%d]" % (where, g.get("id"), j), set())
		for j, it in enumerate(eq.get("fixed", [])):
			self.equip_item(it, "%s.fixed[%d]" % (where, j), set())

	def run(self) -> list:
		d = self.d
		if d.get("format") != FORMAT:
			self.err("format", "not a table-imp-rules file")
			return self.errors
		fv = d.get("format_version")
		if not isinstance(fv, int) or isinstance(fv, bool):
			self.err("format_version", "missing")
			return self.errors
		if fv > FORMAT_VERSION:
			self.err("format_version", "This rules package needs a newer Table Imp.")
			return self.errors
		for k in ("id", "version", "edition", "system", "license", "attribution"):
			if not isinstance(d.get(k), str) or not d.get(k):
				self.err(k, "missing")
		if not isinstance(d.get("title"), dict) or not d["title"].get("en"):
			self.err("title", "needs {en, de}")
		elif re.search(r"dungeons|d&d", json.dumps(d["title"]).lower()):
			self.err("title", "no product identity in titles")
		for table, lim in LIMITS.items():
			t = d.get(table, {})
			if not isinstance(t, dict):
				self.err(table, "must be an object")
				continue
			if len(t) > lim:
				self.err(table, "more than %d entries" % lim)
			self.names(table)
		core = d.get("core")
		if not isinstance(core, dict):
			self.err("core", "missing")
			return self.errors
		for k in ("abilities", "skills", "pb", "xp", "ability_max", "attunement_max", "mc_slots", "point_buy", "standard_array"):
			if k not in core:
				self.err("core." + k, "missing")
		if len(core.get("pb", [])) != 20 or len(core.get("xp", [])) != 20 or len(core.get("mc_slots", [])) != 20:
			self.err("core", "pb, xp and mc_slots need 20 rows")
		for s, a in (core.get("skills") or {}).items():
			if a not in ABILITIES:
				self.err("core.skills." + s, "unknown ability")
		features = d.get("features", {})
		subclasses = d.get("subclasses", {})
		spells = d.get("spells", {})
		feats = d.get("feats", {})
		for lid, lst in self.lists.items():
			if not isinstance(lst, list):
				self.err("lists." + lid, "must be an array")
		# classes
		for cs, c in self.classes.items():
			w = "classes." + cs
			if not isinstance(c.get("hd"), int):
				self.err(w, "hd missing")
			rows = c.get("levels", [])
			if len(rows) != 20:
				self.err(w, "needs 20 level rows")
			for i, row in enumerate(rows):
				for fid in row.get("f", []):
					if fid not in features:
						self.err("%s.levels[%d]" % (w, i), "unknown feature %r" % (fid,))
			for col, vals in (c.get("columns") or {}).items():
				if len(vals) != 20:
					self.err(w, "column %s needs 20 values" % col)
			cast = c.get("cast")
			if cast is not None:
				if cast.get("type") not in CAST_TYPES:
					self.err(w, "cast type")
				if cast.get("ability") not in ABILITIES:
					self.err(w, "cast ability")
				sw = cast.get("swap")
				if not isinstance(sw, dict):
					self.err(w, "cast needs swap")
				else:
					for k in ("spells", "cantrips"):
						if sw.get(k) not in SWAP_MODES:
							self.err(w, "swap.%s mode %r" % (k, sw.get(k)))
			if "equip" in c:
				self.equip(c["equip"], w + ".equip")
			mc = c.get("mc", {})
			for j, ch in enumerate((mc.get("gain") or {}).get("choose", [])):
				self.effects([dict(ch, op="choose")], "%s.mc.gain.choose[%d]" % (w, j))
			self.effects(c.get("effects", []), w)
			for sc in c.get("subclasses", []):
				if sc not in subclasses:
					self.err(w, "unknown subclass " + sc)
		for ss, sc in subclasses.items():
			w = "subclasses." + ss
			if sc.get("class") not in self.classes:
				self.err(w, "unknown class")
			for lv, fids in (sc.get("features") or {}).items():
				for fid in fids:
					if fid not in features:
						self.err(w, "unknown feature %r" % (fid,))
			for lv, refs in (sc.get("spells") or {}).items():
				for r in refs:
					if r not in spells:
						self.err(w, "unknown spell %r" % (r,))
			for land, table in (sc.get("spells_by_land") or {}).items():
				for lv, refs in table.items():
					for r in refs:
						if r not in spells:
							self.err(w, "unknown spell %r" % (r,))
		for fs, f in features.items():
			self.effects(f.get("effects", []), "features." + fs)
			if "prereq" in f:
				self.prereq(f["prereq"], "features.%s.prereq" % fs)
			if "repeatable" in f and not isinstance(f["repeatable"], bool):
				self.err("features." + fs, "repeatable must be true or false")
		for sp, s in (d.get("species") or {}).items():
			w = "species." + sp
			self.effects(s.get("effects", []), w)
			for t in s.get("traits", []):
				if t not in features:
					self.err(w, "unknown trait %r" % (t,))
			for ln, l in (s.get("lineages") or {}).items():
				self.effects(l.get("effects", []), "%s.lineages.%s" % (w, ln))
				for t in l.get("traits", []):
					if t not in features:
						self.err(w, "unknown trait %r" % (t,))
		for bs, b in (d.get("backgrounds") or {}).items():
			w = "backgrounds." + bs
			ref = (b.get("feat") or {}).get("ref")
			if ref is not None and ref not in feats:
				self.err(w, "unknown feat %r" % (ref,))
			if "equip" in b:
				self.equip(b["equip"], w + ".equip")
			self.effects(b.get("effects", []), w)
		for fs, f in feats.items():
			self.effects(f.get("effects", []), "feats." + fs)
		for ms, m in (d.get("magic_items") or {}).items():
			w = "magic_items." + ms
			self.effects(m.get("effects", []), w, item=True)
			base = m.get("base")
			if base and base not in ITEM_BASES and base not in d.get("armor", {}) and base not in d.get("weapons", {}) and base not in d.get("gear", {}):
				self.err(w, "unknown base %r" % (base,))
			plus = m.get("plus")
			if plus is not None and (not isinstance(plus, list) or not all(isinstance(p, int) for p in plus)):
				self.err(w, "plus must be an array of ints")
			if not isinstance(m.get("attune"), bool):
				self.err(w, "attune must be a bool")
		for ws, wpn in (d.get("weapons") or {}).items():
			if wpn.get("cat") not in ("simple", "martial"):
				self.err("weapons." + ws, "cat")
		for a_s, a in (d.get("armor") or {}).items():
			if a.get("cat") not in ("light", "medium", "heavy", "shield"):
				self.err("armor." + a_s, "cat")
		for g_s, g in (d.get("gear") or {}).items():
			for c in g.get("pack", []):
				r = c.get("ref") if isinstance(c, dict) else c
				if r not in d.get("gear", {}) and r not in d.get("weapons", {}) and r not in d.get("armor", {}):
					self.err("gear." + g_s, "unknown pack content %r" % (r,))
		for sp, s in spells.items():
			if not isinstance(s.get("level"), int) or not 0 <= s["level"] <= 9:
				self.err("spells." + sp, "level")
			for c in s.get("classes", []):
				if c not in self.classes:
					self.err("spells." + sp, "unknown class %r" % (c,))
			dmg = s.get("damage")
			if dmg is not None and dmg.get("scale") not in DAMAGE_SCALES:
				self.err("spells." + sp, "damage scale")
			if "range_ft" in s and (not isinstance(s["range_ft"], int) or isinstance(s["range_ft"], bool) or s["range_ft"] < 0):
				self.err("spells." + sp, "range_ft must be a whole number of feet (0 or more)")
		return self.errors


def check(data, size_bytes: int = 0) -> list:
	if not isinstance(data, dict):
		return ["root: not an object"]
	errors = []
	if size_bytes > MAX_BYTES:
		errors.append("size: file larger than 2 MB")
	return errors + Checker(data).run()


def main(argv) -> int:
	if not argv:
		print("usage: rules_check.py <rules.json> ...")
		return 2
	rc = 0
	for path in argv:
		with open(path, "rb") as f:
			raw = f.read()
		errs = check(json.loads(raw.decode("utf-8")), len(raw))
		for e in errs:
			print("%s: %s" % (path, e))
		print("%s: %s" % (path, "ok" if not errs else "%d error(s)" % len(errs)))
		rc = rc or (1 if errs else 0)
	return rc


if __name__ == "__main__":
	sys.exit(main(sys.argv[1:]))
