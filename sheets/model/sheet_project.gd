class_name SheetProject
extends RefCounted
## Writes the flat projection keys of a character (SheetDoc.PROJECTION_KEYS) from the effective values of a derive, so
## every older reader (Play, tokens, saves, party table, phones) sees the same keys, types and units as before.
##
## The projected values are also stored in sheet.proj (IN the file): foreign_edits() compares the flat keys with it to find
## changes made by other writers (package update, older app on a synced workspace, tests), even after a restart.
##
## Types and units of the flat keys (unchanged): abilities {a: int}, level int (sum of all classes), class_name text
## ("Kämpfer" or "Kämpfer 3 / Magier 2"), subclass / species / background / languages text, ac / hp_max / init_bonus /
## speed (ft) / passive_perception / spell_save_dc int (0 = no caster), darkvision float CELLS (ft / 5),
## save_proficiencies [ability keys].

## Flat projection keys holding display text (a language-only difference is no foreign edit).
const TEXT_KEYS: Array[String] = ["class_name", "subclass", "species", "background", "languages"]
## Flat projection key -> override key (SheetDoc.OVERRIDABLE). abilities -> "ability.<a>", save_proficiencies -> profs.
const OVERRIDE_OF := {"ac": "ac", "hp_max": "hp_max", "init_bonus": "init", "speed": "speed", "passive_perception": "passive_perception",
	"spell_save_dc": "spell_dc", "darkvision": "darkvision_ft", "level": "level", "class_name": "class_text", "subclass": "subclass_text",
	"species": "species_text", "background": "background_text", "languages": "languages_text"}


## The projection {PROJECTION_KEY: value} of `doc` for `derived` (recomputes derived.eff). Keys whose value is unknown are
## left out (null skipped), e.g. level / class_name of a character without any class, or the saves while the rules package
## is missing.
static func values(doc: Dictionary, derived: Dictionary) -> Dictionary:
	var eff := SheetDoc.effective(derived, doc)
	var sh: Dictionary = doc.get("sheet") if doc.get("sheet") is Dictionary else {}
	var ov: Dictionary = sh.get("overrides") if sh.get("overrides") is Dictionary else {}
	var has_classes := _has_classes(sh)
	var out := {}
	# abilities: every score the derive (or an override / sheet.proj) knows; the rest keeps its flat value
	var ab := {}
	var known := false
	var old_ab: Dictionary = doc.get("abilities") if doc.get("abilities") is Dictionary else {}
	for a: String in SheetDoc.ABILITIES:
		if eff.has("ability." + a):
			ab[a] = Store.i(eff["ability." + a], 10)
			known = true
		else:
			ab[a] = Store.i(old_ab.get(a), 10)
	if known:
		out["abilities"] = ab
	if has_classes or ov.has("level"):
		if Store.i(eff.get("level"), 0) > 0:
			out["level"] = Store.i(eff["level"])
	if has_classes or ov.has("class_text"):
		_text(out, "class_name", eff.get("class_text"))
	if has_classes or ov.has("subclass_text"):
		_text(out, "subclass", eff.get("subclass_text"))
	_text(out, "species", eff.get("species_text"))
	_text(out, "background", eff.get("background_text"))
	_text(out, "languages", eff.get("languages_text"))
	for pair: Array in [["ac", "ac"], ["hp_max", "hp_max"], ["init_bonus", "init"], ["speed", "speed"],
			["passive_perception", "passive_perception"], ["spell_save_dc", "spell_dc"]]:
		if eff.get(pair[1]) != null and (eff[pair[1]] is int or eff[pair[1]] is float):
			out[pair[0]] = int(round(float(eff[pair[1]])))
	if eff.get("darkvision_ft") is int or eff.get("darkvision_ft") is float:
		out["darkvision"] = PeopleUtil.ft_to_cells(float(eff["darkvision_ft"]), SheetDoc.FT_PER_CELL)
	var saves: Variant = _saves(doc, derived)
	if saves != null:
		out["save_proficiencies"] = saves
	return out


## Writes the projection into `doc` in place (deep copies) and stores it in sheet.proj. Returns the flat keys whose value
## changed (incl. "hp"). HP: opts.level_up -> hp grows by the growth of hp_max; hp is always clamped to 0..hp_max.
static func write(doc: Dictionary, derived: Dictionary, opts: Dictionary = {}) -> Array[String]:
	var vals := values(doc, derived)
	var changed: Array[String] = []
	var old_max := Store.i(doc.get("hp_max"), 0)
	for k: String in SheetDoc.PROJECTION_KEYS:
		if not vals.has(k):
			continue
		if not doc.has(k) or not SheetDoc.same(doc[k], vals[k]):
			changed.append(k)
		var v: Variant = vals[k]
		doc[k] = v.duplicate(true) if (v is Dictionary or v is Array) else v
	if vals.has("hp_max") and int(vals["hp_max"]) > 0:
		var new_max := int(vals["hp_max"])
		var old_hp: Variant = doc.get("hp")
		var hp := Store.i(old_hp, new_max)
		if bool(opts.get("level_up", false)) and new_max > old_max:
			hp += new_max - old_max
		hp = clampi(hp, 0, new_max)
		if not (old_hp is int or old_hp is float) or not SheetDoc.same(old_hp, hp):
			changed.append("hp")
		doc["hp"] = hp
	if not (doc.get("sheet") is Dictionary):
		doc["sheet"] = {}
	var sh: Dictionary = doc["sheet"]
	if not (sh.get("proj") is Dictionary):
		sh["proj"] = {}
	for k: Variant in vals:
		var v: Variant = vals[k]
		sh["proj"][k] = v.duplicate(true) if (v is Dictionary or v is Array) else v
	return changed


## Flat projection keys whose value differs from sheet.proj -> {key: flat value}. Keys never projected are not compared.
## save_proficiencies compares as a set. `names` decides language-only differences of the text keys:
## names.call(key: String, flat_text: String, projected_text: String) -> bool, true when both name the same refs
## (e.g. "Fighter" and "Kämpfer"): such a change is NOT a foreign edit.
static func foreign_edits(doc: Dictionary, names: Callable = Callable()) -> Dictionary:
	var out := {}
	var sh: Variant = doc.get("sheet")
	if not (sh is Dictionary) or not ((sh as Dictionary).get("proj") is Dictionary):
		return out
	var proj: Dictionary = sh["proj"]
	for k: String in SheetDoc.PROJECTION_KEYS:
		if not proj.has(k) or not doc.has(k):
			continue
		var flat: Variant = doc[k]
		if k == "save_proficiencies":
			if _set_of(flat) == _set_of(proj[k]):
				continue
		elif SheetDoc.same(flat, proj[k]):
			continue
		if k in TEXT_KEYS and names.is_valid() and bool(names.call(k, str(flat), str(proj[k]))):
			continue
		out[k] = flat.duplicate(true) if (flat is Dictionary or flat is Array) else flat
	return out


## Turns foreign edits (foreign_edits output) into overrides, so a following write() keeps them (1.5):
##   helper on  -> origin "foreign": numbers offset (rule = current computed value), texts pin;
##   helper off -> origin "manual" pin.
## A value whose rule cannot be computed (rules package missing) becomes a pin without a rule value; release_pins fills the
## rule in once the rules can be computed again. save_proficiencies become profs_extra.saves / profs_removed.saves entries
## with origin "foreign". Returns the override keys (and "save.<a>" for proficiency changes) that were set.
static func adopt_foreign(doc: Dictionary, derived: Dictionary, edits: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if not (doc.get("sheet") is Dictionary):
		doc["sheet"] = {}
	var sh: Dictionary = doc["sheet"]
	var helper := bool(sh.get("helper", false)) and str(derived.get("rules_state", "")) != "missing"
	for k: Variant in edits:
		var key := str(k)
		var v: Variant = edits[k]
		if key == "abilities" and v is Dictionary:
			var proj_ab: Variant = SheetDoc.dig(sh, ["proj", "abilities"])
			for a: String in SheetDoc.ABILITIES:
				if (v as Dictionary).has(a) and not (proj_ab is Dictionary and SheetDoc.same((proj_ab as Dictionary).get(a), v[a])):
					_adopt(doc, derived, "ability." + a, Store.i(v[a], 10), helper)
					out.append("ability." + a)
		elif key == "save_proficiencies":
			out.append_array(_adopt_saves(sh, derived, _set_of(v)))
		elif OVERRIDE_OF.has(key):
			var ok := str(OVERRIDE_OF[key])
			var value: Variant = v
			if key == "darkvision":
				value = int(round(Store.f(v) * SheetDoc.FT_PER_CELL))
			elif key in TEXT_KEYS:
				value = str(v)
			_adopt(doc, derived, ok, value, helper)
			out.append(ok)
	return out

# ---------------------------------------------------------------- internals

static func _adopt(doc: Dictionary, derived: Dictionary, key: String, value: Variant, helper: bool) -> void:
	if key in SheetDoc.NAME_KEYS and str(value).strip_edges().is_empty():
		# an emptied name is no own value: the name the sheet knows comes back (SheetDoc.NAME_KEYS)
		SheetDoc.clear_override(doc, key)
		return
	var r: Variant = SheetDoc.computed(derived, key)
	if str(derived.get("rules_state", "")) == "missing":
		r = null
	if helper:
		var mode := "offset" if (r != null and not (key in SheetDoc.TEXT_KEYS) and key != "level") else "pin"
		SheetDoc.set_override(doc, key, value, r, "foreign", mode)
	else:
		SheetDoc.set_override(doc, key, value, r, "manual", "pin")


static func _adopt_saves(sh: Dictionary, derived: Dictionary, wanted: Array) -> Array[String]:
	var out: Array[String] = []
	var now: Array = []
	var proj_saves: Variant = SheetDoc.dig(sh, ["proj", "save_proficiencies"])
	if derived.get("saves") is Dictionary and str(derived.get("rules_state", "")) != "missing":
		for a: String in SheetDoc.ABILITIES:
			if Store.f(SheetDoc.dig(derived, ["saves", a, "prof"]), 0.0) >= 1.0:
				now.append(a)
	elif proj_saves is Array:
		now = _set_of(proj_saves)
	if not (sh.get("profs_extra") is Dictionary):
		sh["profs_extra"] = {}
	if not (sh["profs_extra"].get("saves") is Array):
		sh["profs_extra"]["saves"] = []
	if not (sh.get("profs_removed") is Dictionary):
		sh["profs_removed"] = {}
	if not (sh["profs_removed"].get("saves") is Array):
		sh["profs_removed"]["saves"] = []
	var extra: Array = sh["profs_extra"]["saves"]
	var removed: Array = sh["profs_removed"]["saves"]
	for a: String in SheetDoc.ABILITIES:
		if a in wanted and not (a in now):
			_drop_key(removed, a)
			_drop_key(extra, a)
			extra.append({"key": a, "origin": "foreign"})
			out.append("save." + a)
		elif a in now and not (a in wanted):
			_drop_key(extra, a)
			_drop_key(removed, a)
			removed.append({"key": a, "origin": "foreign"})
			out.append("save." + a)
	return out


## Removes the entries for ability `a` (plain strings or {key}) from a profs list.
static func _drop_key(list: Array, a: String) -> void:
	for i in range(list.size() - 1, -1, -1):
		var e: Variant = list[i]
		if (e is Dictionary and str((e as Dictionary).get("key", "")) == a) or (e is String and e == a):
			list.remove_at(i)


static func _has_classes(sh: Dictionary) -> bool:
	return (sh.get("levels") is Array and not (sh["levels"] as Array).is_empty()) \
		or (sh.get("classes_free") is Array and not (sh["classes_free"] as Array).is_empty())


static func _text(out: Dictionary, key: String, v: Variant) -> void:
	if v != null:
		out[key] = str(v)


## Save proficiencies of the derive in ability order; while the rules package is missing the last projected list.
static func _saves(doc: Dictionary, derived: Dictionary) -> Variant:
	var missing := str(derived.get("rules_state", "")) == "missing"
	if missing or not (derived.get("saves") is Dictionary):
		var p: Variant = SheetDoc.dig(doc, ["sheet", "proj", "save_proficiencies"])
		return (p as Array).duplicate() as Variant if p is Array else null
	var out: Array = []
	for a: String in SheetDoc.ABILITIES:
		if Store.f(SheetDoc.dig(derived, ["saves", a, "prof"]), 0.0) >= 1.0:
			out.append(a)
	return out


## Sorted unique strings of an Array (other values -> []).
static func _set_of(v: Variant) -> Array:
	var out: Array = []
	if v is Array:
		for e: Variant in v:
			var s := str((e as Dictionary).get("key", "")) if e is Dictionary else str(e)
			if not s.is_empty() and not (s in out):
				out.append(s)
	out.sort()
	return out
