class_name Multiclass
extends RefCounted
## Multiclassing (design 2.8 (7)): prerequisites, caster level, the shared spell slot table, pact magic and the
## proficiencies a new class grants. Pure and static.

const ABILITIES := ["str", "dex", "con", "int", "wis", "cha"]


## Does a set of ability scores meet a class's multiclass prerequisite (classes.<c>.mc.req: {all: {ab: n}, any: {ab: n}})?
## -> {ok, missing: [{ability, need}], any: bool (the missing entries are alternatives)}
static func meets(doc_abilities: Dictionary, rs: RuleSet, class_slug: String) -> Dictionary:
	var mc: Variant = rs.klass(class_slug).get("mc", {})
	var req: Variant = (mc as Dictionary).get("req", {}) if mc is Dictionary else {}
	var missing: Array = []
	var any_failed := false
	if req is Dictionary:
		var all: Variant = (req as Dictionary).get("all", {})
		if all is Dictionary:
			for a: Variant in all:
				if Store.i(doc_abilities.get(a, 10), 10) < Store.i(all[a]):
					missing.append({"ability": str(a), "need": Store.i(all[a])})
		var any: Variant = (req as Dictionary).get("any", {})
		if any is Dictionary and not (any as Dictionary).is_empty():
			var ok_any := false
			var alts: Array = []
			for a: Variant in any:
				if Store.i(doc_abilities.get(a, 10), 10) >= Store.i(any[a]):
					ok_any = true
				alts.append({"ability": str(a), "need": Store.i(any[a])})
			if not ok_any:
				any_failed = true
				missing.append_array(alts)
	return {"ok": missing.is_empty(), "missing": missing, "any": any_failed}


## Can the character take a level in class_slug? Continuing a class is always possible; a NEW class needs the
## prerequisites of every current class AND of the new class (scores after bonuses).
## -> {ok, missing: [{class, ability, need}], new: bool}
static func can_add(doc: Dictionary, rs: RuleSet, class_slug: String) -> Dictionary:
	if rs.klass(class_slug).is_empty():
		return {"ok": false, "missing": [], "new": true, "unknown": true}
	var levels := CharCalc.class_levels(doc)
	if levels.has(class_slug) or levels.is_empty():
		return {"ok": true, "missing": [], "new": levels.is_empty()}
	var scores := CharCalc.scores(doc, rs)
	var missing: Array = []
	var classes: Array = levels.keys()
	classes.append(class_slug)
	for c: Variant in classes:
		var m := meets(scores, rs, str(c))
		for x: Variant in m["missing"]:
			var row: Dictionary = (x as Dictionary).duplicate()
			row["class"] = str(c)
			row["any"] = bool(m["any"])
			missing.append(row)
	return {"ok": missing.is_empty(), "missing": missing, "new": true}


## Spellcasting type of a class (with its subclass): "full" | "half" | "third" | "pact" | "".
static func caster_type(rs: RuleSet, class_slug: String, subclass_slug: String = "") -> String:
	var cast := rs.cast_of(class_slug)
	if cast.is_empty() and not subclass_slug.is_empty():
		var sc: Variant = rs.subclass(subclass_slug).get("cast", {})
		cast = sc if sc is Dictionary else {}
	return str(cast.get("type", "")) if not cast.is_empty() else ""


## Multiclass caster level: full casters count fully, half casters half (2024 rounded up, 2014 down), third casters a
## third (rounded down); pact magic does not count.
static func caster_level(class_levels: Dictionary, rs: RuleSet, subclasses: Dictionary) -> int:
	var total := 0
	var up := rs.adapter.half_caster_round_up()
	for c: Variant in class_levels:
		var lv := Store.i(class_levels[c])
		match caster_type(rs, str(c), str(subclasses.get(c, ""))):
			"full":
				total += lv
			"half":
				total += ceili(lv / 2.0) if up else lv / 2
			"third":
				total += lv / 3
	return total


## Spell slots [max of spell level 1, 2, …] (no trailing zeros). One spellcasting class → its own table; two or more →
## the multiclass table (core.mc_slots) at the caster level. Pact slots are separate (pact()).
static func slots(class_levels: Dictionary, rs: RuleSet, subclasses: Dictionary) -> Array:
	var casters: Array = []
	for c: Variant in class_levels:
		var t := caster_type(rs, str(c), str(subclasses.get(c, "")))
		if t in ["full", "half", "third"]:
			# a class counts once it casts at its level (a 2014 paladin 1 has no Spellcasting yet)
			if not rs.class_slots(str(c), Store.i(class_levels[c])).is_empty() or t == "third":
				casters.append(str(c))
	if casters.is_empty():
		return []
	if casters.size() == 1:
		var own := rs.class_slots(str(casters[0]), Store.i(class_levels[casters[0]]))
		if not own.is_empty():
			return own
	var cl := caster_level(class_levels, rs, subclasses)
	var table: Variant = rs.core("mc_slots", [])
	if cl < 1 or not (table is Array) or (table as Array).is_empty():
		return []
	var row: Variant = table[mini(cl, (table as Array).size()) - 1]
	var out: Array = []
	if row is Array:
		for v: Variant in row:
			out.append(Store.i(v))
	while not out.is_empty() and int(out[-1]) == 0:
		out.pop_back()
	return out


## Pact magic of the pact-casting classes: {level, max}. A row "pact": [n, level] / {n, level} is used when present;
## otherwise the class's slot row "s" (e.g. [0, 2] = two 2nd-level pact slots).
static func pact(class_levels: Dictionary, rs: RuleSet) -> Dictionary:
	var out := {"level": 0, "max": 0}
	for c: Variant in class_levels:
		if caster_type(rs, str(c)) != "pact":
			continue
		var lv := Store.i(class_levels[c])
		var row := rs.class_row(str(c), lv)
		var n := 0
		var sl := 0
		var p: Variant = row.get("pact")
		if p is Array and (p as Array).size() >= 2:
			n = Store.i(p[0])
			sl = Store.i(p[1])
		elif p is Dictionary:
			n = Store.i((p as Dictionary).get("n", 0))
			sl = Store.i((p as Dictionary).get("level", 0))
		else:
			var s := rs.class_slots(str(c), lv)
			if not s.is_empty():
				sl = s.size()
				n = int(s[-1])
		if sl > int(out["level"]) or (sl == int(out["level"]) and n > int(out["max"])):
			out = {"level": sl, "max": n}
	return out


## What a class grants when it is NOT the first class (classes.<c>.mc.gain): {armor, weapons, tools, skills, choose}.
static func proficiencies_gained(rs: RuleSet, class_slug: String) -> Dictionary:
	var mc: Variant = rs.klass(class_slug).get("mc", {})
	var gain: Variant = (mc as Dictionary).get("gain", {}) if mc is Dictionary else {}
	return (gain as Dictionary).duplicate(true) if gain is Dictionary else {}
