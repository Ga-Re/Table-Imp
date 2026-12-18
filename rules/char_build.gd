class_name CharBuild
extends RefCounted
## Pure character transforms (design 2.2): every function takes (doc, rs, args) and returns
## {ok, doc (a deep copy with the change), changed: [paths], error (translated text), errors: [issues], result: {…}}.
## The input doc is never changed. With the rules helper on (sheet.helper and a rule set), an action that would add an
## error (CharValidate.check_action) is refused: ok false, doc = the unchanged input. With the helper off everything is
## applied; the issues are returned as hints only.
##
## Bookkeeping for exact undo: add_level stores what it changed in the new level entry ("undo"), so remove_last_level
## restores the previous state exactly (subclass, ASI/feat, choices, spells, swap budget).

const SHEET_VERSION := 1


## A new character (Model.character + an empty sheet of version 1).
static func new_doc(name: String, rules_id: String, template_id: String, helper: bool) -> Dictionary:
	var doc := Model.character(name)
	doc["sheet"] = empty_sheet(rules_id, template_id, helper)
	if not doc.has("save_proficiencies"):
		doc["save_proficiencies"] = []
	return doc


## The sheet key with every default (design 1.2).
static func empty_sheet(rules_id: String, template_id: String, helper: bool) -> Dictionary:
	return {"v": SHEET_VERSION, "rules": rules_id, "rules_version": "", "template": template_id, "template_version": "", "helper": helper,
		"rev": 0, "proj": {}, "legacy_until": 0, "swaps": {},
		"abilities_base": {"str": 8, "dex": 8, "con": 8, "int": 8, "wis": 8, "cha": 8}, "abilities_method": "manual", "abilities_rolls": [],
		"abilities_final": false, "species": {"ref": "", "name": "", "lineage": "", "size": ""}, "background": {"ref": "", "name": "", "asi": {}},
		"levels": [], "subclasses": {}, "classes_free": [], "choices": {}, "feats": [], "asi": [],
		"profs_extra": {"skills": {}, "saves": [], "armor": [], "weapons": [], "tools": [], "languages": []}, "profs_removed": {"saves": []},
		"spells": [], "slots_used": {}, "pact_used": 0, "hit_dice_spent": {}, "resources": {}, "items": [], "attacks_extra": [],
		"inspiration": false, "xp": 0,
		"text": {"appearance": "", "backstory": "", "personality": "", "ideals": "", "bonds": "", "flaws": "", "allies": "", "other": ""},
		"custom": {}, "overrides": {}, "mapped": {}}


## True when the rules helper is effective: sheet.helper and the rule set is available.
static func helper_on(doc: Dictionary, rs: RuleSet) -> bool:
	return rs != null and bool(CharCalc.sheet_of(doc).get("helper", false))


# ================================================================ public actions

static func set_abilities(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	return run(doc, rs, "set_abilities", a)


static func set_species(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	return run(doc, rs, "set_species", a)


static func set_background(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	return run(doc, rs, "set_background", a)


static func add_level(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	return run(doc, rs, "add_level", a)


static func remove_last_level(doc: Dictionary, rs: RuleSet, a: Dictionary = {}) -> Dictionary:
	return run(doc, rs, "remove_last_level", a)


static func set_subclass(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	return run(doc, rs, "set_subclass", a)


static func set_choice(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	return run(doc, rs, "set_choice", a)


static func add_feat(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	return run(doc, rs, "add_feat", a)


static func remove_feat(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	return run(doc, rs, "remove_feat", a)


static func add_spell(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	return run(doc, rs, "add_spell", a)


static func set_spell_state(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	return run(doc, rs, "set_spell_state", a)


static func remove_spell(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	return run(doc, rs, "remove_spell", a)


static func add_item(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	return run(doc, rs, "add_item", a)


static func update_item(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	return run(doc, rs, "update_item", a)


static func remove_item(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	return run(doc, rs, "remove_item", a)


## Starting equipment: {class: {option} | {groups: {gid: index}} | {wealth: gp}, background: {option}, picks: {pick id: slug | [slugs]}}.
## Adds the items; the gold is RETURNED (result.gp and gp, in GP) – the caller puts it into the campaign purse.
static func apply_starting_equipment(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	var r := run(doc, rs, "apply_starting_equipment", a)
	r["gp"] = int((r.get("result", {}) as Dictionary).get("gp", 0))
	return r


static func grant_swaps(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	return run(doc, rs, "grant_swaps", a)


## {key, value | null}: a manual override (free mode). With the helper on only removing is allowed.
static func set_override(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	if helper_on(doc, rs) and a.get("value") != null:
		var iss := CharValidate.issue("error", "helper_locked", str(a.get("key", "")))
		return _refuse(doc, [iss])
	return run(doc, rs, "set_override", a)


## Turn the rules helper on or off. on: refused without a rule set (rules_missing) or while CharValidate.check reports
## errors (returned with their fix actions); manual overrides are dropped (manual "drop") or kept as import offsets
## ("offset", numbers; texts become import pins). off: import/foreign overrides become manual pins with their effective
## value; without a rule set the last projected values (sheet.proj) become manual pins, so a free sheet keeps every number.
static func set_helper(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	var on := bool(a.get("on", true))
	var d: Dictionary = doc.duplicate(true)
	var sheet := _sheet(d)
	var ov: Dictionary = sheet["overrides"]
	if on:
		if rs == null:
			var iss := CharValidate.issue("error", "rules_missing", "rules", [RuleSets.known_title(str(sheet.get("rules", "")))])
			return _refuse(doc, [iss])
		var probe: Dictionary = d.duplicate(true)
		_sheet(probe)["helper"] = true
		var der := CharCalc.derive(probe, rs)
		var errs := CharValidate.errors_of(der["issues"])
		if not errs.is_empty():
			var r := _refuse(doc, errs)
			r["error"] = I18n.t(str(CharValidate.MSG["helper_errors"])) + " " + CharValidate.text(errs[0])
			return r
		var mode := str(a.get("manual", "offset"))
		for k: Variant in ov.keys():
			var o: Dictionary = ov[k]
			if str(o.get("origin", "manual")) != "manual":
				continue
			if mode == "drop":
				ov.erase(k)
				continue
			var r2: Variant = CharCalc.rule_value(der, str(k))
			var numeric := (o.get("value") is int or o.get("value") is float) and (r2 is int or r2 is float)
			ov[k] = {"value": o.get("value"), "rule": r2, "origin": "import", "mode": "offset" if numeric else "pin",
				"note": str(o.get("note", "")), "at": int(Time.get_unix_time_from_system())}
		sheet["helper"] = true
	else:
		var der2 := CharCalc.derive(d, rs)
		for k: Variant in ov.keys():
			var o: Dictionary = ov[k]
			if str(o.get("origin", "manual")) == "manual":
				continue
			var r3: Variant = CharCalc.rule_value(der2, str(k))
			ov[k] = {"value": CharCalc.override_effective(o, r3), "rule": r3, "origin": "manual", "mode": "pin", "note": str(o.get("note", "")),
				"at": int(Time.get_unix_time_from_system())}
		if rs == null:
			_pin_projection(d, der2)
		sheet["helper"] = false
	return {"ok": true, "doc": d, "changed": ["sheet.helper", "sheet.overrides", "sheet.profs_extra"], "error": "", "errors": [], "result": {}}


## Projection key → override key (+ scale) for turning sheet.proj into manual pins (3.6).
const PROJ_TO_OVERRIDE := {"ac": "ac", "hp_max": "hp_max", "init_bonus": "init", "speed": "speed", "passive_perception": "passive_perception",
	"spell_save_dc": "spell_dc", "darkvision": "darkvision_ft", "class_name": "class_text", "subclass": "subclass_text", "species": "species_text",
	"background": "background_text", "languages": "languages_text", "level": "level"}


static func _pin_projection(d: Dictionary, der: Dictionary) -> void:
	var sheet := _sheet(d)
	var proj: Dictionary = sheet.get("proj", {}) if sheet.get("proj") is Dictionary else {}
	var ov: Dictionary = sheet["overrides"]
	var now := int(Time.get_unix_time_from_system())
	for pk: String in PROJ_TO_OVERRIDE:
		var key: String = PROJ_TO_OVERRIDE[pk]
		if ov.has(key) or not proj.has(pk) or proj[pk] == null:
			continue
		var v: Variant = proj[pk]
		if pk == "darkvision":
			v = int(round(Store.f(v) * 5.0))
		ov[key] = {"value": v, "rule": CharCalc.rule_value(der, key), "origin": "manual", "mode": "pin", "note": "", "at": now}
	if proj.get("abilities") is Dictionary:
		for ab: Variant in proj["abilities"]:
			if not ov.has("ability." + str(ab)):
				ov["ability." + str(ab)] = {"value": Store.i(proj["abilities"][ab], 10), "rule": CharCalc.rule_value(der, "ability." + str(ab)),
					"origin": "manual", "mode": "pin", "note": "", "at": now}
	if proj.get("save_proficiencies") is Array:
		var saves: Array = sheet["profs_extra"]["saves"]
		for s: Variant in proj["save_proficiencies"]:
			if not saves.any(func(x: Variant) -> bool: return (str((x as Dictionary).get("key", "")) if x is Dictionary else str(x)) == str(s)):
				saves.append({"key": str(s), "origin": "manual"})


## Switch the rule set (2014 ⇄ 2024 or a package rule set). Slugs present in both stay (also lineage ⇄ subrace);
## the rest is reported in result.issues: unknown classes become free classes, unknown species/background keep their
## name as free text, unknown subclasses/feats are dropped, unknown spells/items keep their row without a rules ref.
static func set_rules(doc: Dictionary, rs_new: RuleSet, a: Dictionary) -> Dictionary:
	var d: Dictionary = doc.duplicate(true)
	var sheet := _sheet(d)
	if rs_new == null:
		return _refuse(doc, [CharValidate.issue("error", "rules_missing", "rules", [RuleSets.known_title(str(a.get("rules", "")))])])
	var issues: Array = []
	sheet["rules"] = rs_new.id
	sheet["rules_version"] = rs_new.version
	if a.has("template"):
		sheet["template"] = str(a["template"])
	var sp: Dictionary = sheet["species"]
	var sref := str(sp.get("ref", ""))
	if not sref.is_empty() and rs_new.species(sref).is_empty():
		issues.append(CharValidate.issue("warn", "unknown_ref", "species", [sref]))
		sp["name"] = RuleSet.pretty(sref) if str(sp.get("name", "")).is_empty() else sp["name"]
		sp["ref"] = ""
		sp["lineage"] = ""
	elif not str(sp.get("lineage", "")).is_empty() and rs_new.lineage(str(sp["lineage"]), sref).is_empty():
		issues.append(CharValidate.issue("warn", "unknown_ref", "species.lineage", [str(sp["lineage"])]))
		sp["lineage"] = ""
	var bg: Dictionary = sheet["background"]
	var bref := str(bg.get("ref", ""))
	if not bref.is_empty() and rs_new.background(bref).is_empty():
		issues.append(CharValidate.issue("warn", "unknown_ref", "background", [bref]))
		bg["name"] = RuleSet.pretty(bref) if str(bg.get("name", "")).is_empty() else bg["name"]
		bg["ref"] = ""
	var keep: Array = []
	var free := {}
	for row: Variant in sheet["levels"]:
		var cls := str((row as Dictionary).get("class", "")) if row is Dictionary else ""
		if rs_new.klass(cls).is_empty():
			free[cls] = int(free.get(cls, 0)) + 1
		else:
			keep.append(row)
	for cls: Variant in free:
		issues.append(CharValidate.issue("warn", "unknown_ref", "levels", [str(cls)]))
		(sheet["classes_free"] as Array).append({"name": RuleSet.pretty(str(cls)), "level": int(free[cls])})
	sheet["levels"] = keep
	var subs: Dictionary = sheet["subclasses"]
	for cls: Variant in subs.keys():
		var sd := rs_new.subclass(str(subs[cls]))
		if sd.is_empty() or str(sd.get("class", "")) != str(cls) or free.has(cls):
			issues.append(CharValidate.issue("warn", "unknown_ref", "subclasses." + str(cls), [str(subs[cls])]))
			subs.erase(cls)
	sheet["feats"] = (sheet["feats"] as Array).filter(func(f: Variant) -> bool:
		var ok := f is Dictionary and not rs_new.feat(str((f as Dictionary).get("ref", ""))).is_empty()
		if not ok:
			issues.append(CharValidate.issue("warn", "unknown_ref", "feats", [str((f as Dictionary).get("ref", "")) if f is Dictionary else ""]))
		return ok)
	for s: Variant in sheet["spells"]:
		if s is Dictionary and not str((s as Dictionary).get("ref", "")).is_empty() and rs_new.spell(str(s["ref"])).is_empty():
			issues.append(CharValidate.issue("warn", "unknown_ref", "spells", [str(s["ref"])]))
			s["name"] = RuleSet.pretty(str(s["ref"])) if str(s.get("name", "")).is_empty() else s["name"]
			s["ref"] = ""
			s["src"] = "manual"
	for it: Variant in sheet["items"]:
		if it is Dictionary and not str((it as Dictionary).get("ref", "")).is_empty() and RuleEffects.item_data(it, rs_new).is_empty():
			issues.append(CharValidate.issue("warn", "unknown_ref", "items." + str(it.get("uid", "")), [str(it["ref"])]))
			it["name"] = RuleSet.pretty(str(it["ref"])) if str(it.get("name", "")).is_empty() else it["name"]
			it["ref"] = ""
	sheet["swaps"] = {}
	return {"ok": true, "doc": d, "changed": ["sheet"], "error": "", "errors": issues, "result": {"issues": issues}}


# ================================================================ dispatcher

## Validate (helper on) and apply an action by name.
static func run(doc: Dictionary, rs: RuleSet, action: String, a: Dictionary) -> Dictionary:
	if helper_on(doc, rs):
		var iss := CharValidate.check_action(doc, rs, action, a)
		if CharValidate.has_error(iss):
			return _refuse(doc, iss)
		var a2 := a.duplicate()
		a2["_helper"] = true
		var res := apply_raw(doc, rs, action, a2)
		res["errors"] = iss
		return res
	return apply_raw(doc, rs, action, a)


## Apply an action WITHOUT validation (CharValidate.check_action simulates with it). -> result dict (see the class doc);
## a malformed request gives ok false with code/args.
static func apply_raw(doc: Dictionary, rs: RuleSet, action: String, a: Dictionary) -> Dictionary:
	var d: Dictionary = doc.duplicate(true)
	_sheet(d)
	var r: Dictionary = {}
	match action:
		"set_abilities":
			r = _set_abilities(d, a)
		"set_species":
			r = _set_species(d, a)
		"set_background":
			r = _set_background(d, a)
		"add_level":
			r = _add_level(d, rs, a)
		"remove_last_level":
			r = _remove_last_level(d, rs)
		"set_subclass":
			r = _set_subclass(d, a)
		"set_choice":
			r = _set_choice(d, a)
		"add_feat":
			r = _add_feat(d, a)
		"remove_feat":
			r = _remove_feat(d, a)
		"add_spell":
			r = _add_spell(d, rs, a)
		"set_spell_state":
			r = _set_spell_state(doc, d, rs, a)
		"remove_spell":
			r = _remove_spell(doc, d, rs, a)
		"add_item":
			r = _add_item(d, rs, a)
		"update_item":
			r = _update_item(d, a)
		"remove_item":
			r = _remove_item(d, a)
		"apply_starting_equipment":
			r = _starting_equipment(d, rs, a)
		"set_override":
			r = _set_override(d, rs, a)
		"grant_swaps":
			r = _grant_swaps(d, rs, a)
		_:
			r = {"ok": false, "code": "choice_invalid", "args": [action]}
	if not bool(r.get("ok", true)):
		var iss := CharValidate.issue("error", str(r.get("code", "choice_invalid")), action, r.get("args", [action]))
		var f := _refuse(doc, [iss])
		f["code"] = iss["code"]
		f["args"] = iss["args"]
		return f
	if action in ["set_choice", "add_level"]:
		_carry_options(doc, d, rs, action, a)
	return {"ok": true, "doc": d, "changed": r.get("changed", []), "error": "", "errors": [], "result": r.get("result", {})}


## The own choices of repeatable options follow their copy when a choice change removes or renumbers copies
## (RuleEffects.carry_option_choices); add_level records what it moved in the level's undo so removing the level restores it.
static func _carry_options(before: Dictionary, d: Dictionary, rs: RuleSet, action: String, a: Dictionary) -> void:
	if rs == null:
		return
	var explicit := {}
	if action == "set_choice":
		explicit[str(a.get("id", ""))] = true
	elif a.get("choices") is Dictionary:
		for k: Variant in a["choices"]:
			explicit[str(k)] = true
	var moves := RuleEffects.carry_option_choices(before, d, rs, explicit)
	if moves.is_empty():
		return
	var s := _sheet(d)
	var undo: Dictionary = {}
	if action == "add_level" and not (s["levels"] as Array).is_empty() and (s["levels"] as Array)[-1] is Dictionary:
		var entry: Dictionary = (s["levels"] as Array)[-1]
		if not (entry.get("undo") is Dictionary):
			entry["undo"] = {}
		if not (entry["undo"].get("choices") is Dictionary):
			entry["undo"]["choices"] = {}
		undo = entry["undo"]["choices"]
	for id: Variant in moves:
		if action == "add_level" and not undo.has(str(id)):
			undo[str(id)] = (s["choices"] as Dictionary).get(str(id), null)
		_put_choice(s, str(id), moves[id] if moves[id] != null else [])


static func _refuse(doc: Dictionary, issues: Array) -> Dictionary:
	var errs := CharValidate.errors_of(issues)
	var first: Dictionary = errs[0] if not errs.is_empty() else (issues[0] if not issues.is_empty() else {})
	return {"ok": false, "doc": doc, "changed": [], "error": CharValidate.text(first) if not first.is_empty() else "", "errors": issues, "result": {}}


## doc.sheet, created/filled with the 1.2 defaults (in place) so every action can rely on the keys.
static func _sheet(d: Dictionary) -> Dictionary:
	if not (d.get("sheet") is Dictionary) or (d["sheet"] as Dictionary).is_empty():
		d["sheet"] = empty_sheet("", "", false)
	var s: Dictionary = d["sheet"]
	var defaults := empty_sheet("", "", false)
	for k: String in defaults:
		if not s.has(k) or typeof(s[k]) != typeof(defaults[k]) and (defaults[k] is Dictionary or defaults[k] is Array):
			s[k] = defaults[k]
	if s["profs_extra"] is Dictionary:
		for k2: String in ["saves", "armor", "weapons", "tools", "languages"]:
			if not ((s["profs_extra"] as Dictionary).get(k2) is Array):
				s["profs_extra"][k2] = []
		if not ((s["profs_extra"] as Dictionary).get("skills") is Dictionary or (s["profs_extra"] as Dictionary).get("skills") is Array):
			s["profs_extra"]["skills"] = {}
	if not ((s["profs_removed"] as Dictionary).get("saves") is Array):
		s["profs_removed"]["saves"] = []
	return s


# ================================================================ implementations (d = the working copy)

static func _set_abilities(d: Dictionary, a: Dictionary) -> Dictionary:
	var s := _sheet(d)
	var base: Dictionary = a.get("base", {}) if a.get("base") is Dictionary else {}
	for ab: String in CharCalc.ABILITIES:
		if base.has(ab):
			s["abilities_base"][ab] = Store.i(base[ab], 10)
	var method := str(a.get("method", s.get("abilities_method", "manual")))
	s["abilities_method"] = method
	if a.get("rolls") is Array:
		s["abilities_rolls"] = (a["rolls"] as Array).duplicate(true)
	s["abilities_final"] = method == "legacy"
	return {"changed": ["sheet.abilities_base", "sheet.abilities_method", "sheet.abilities_rolls", "sheet.abilities_final"]}


static func _set_species(d: Dictionary, a: Dictionary) -> Dictionary:
	var s := _sheet(d)
	var sp: Dictionary = s["species"]
	var old := str(sp.get("ref", ""))
	var ref := str(a.get("ref", old))
	if ref != old:
		_erase_choices(s, "species:%s:" % old)
		sp["lineage"] = ""
		sp["size"] = ""
	sp["ref"] = ref
	for k: String in ["lineage", "size", "name"]:
		if a.has(k):
			sp[k] = str(a[k])
	if a.get("choices") is Dictionary:
		for id: Variant in a["choices"]:
			_put_choice(s, str(id), a["choices"][id])
	return {"changed": ["sheet.species", "sheet.choices"]}


static func _set_background(d: Dictionary, a: Dictionary) -> Dictionary:
	var s := _sheet(d)
	var bg: Dictionary = s["background"]
	var old := str(bg.get("ref", ""))
	var ref := str(a.get("ref", old))
	if ref != old:
		_erase_choices(s, "background:%s:" % old)
		bg["asi"] = {}
	bg["ref"] = ref
	if a.has("name"):
		bg["name"] = str(a["name"])
	if a.get("asi") is Dictionary:
		var asi := {}
		for ab: Variant in a["asi"]:
			if Store.i(a["asi"][ab]) != 0:
				asi[str(ab)] = Store.i(a["asi"][ab])
		bg["asi"] = asi
	for key: String in ["feat_choices", "choices"]:
		if a.get(key) is Dictionary:
			for id: Variant in a[key]:
				_put_choice(s, str(id), a[key][id])
	return {"changed": ["sheet.background", "sheet.choices"]}


static func _add_level(d: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	var s := _sheet(d)
	var cls := str(a.get("class", ""))
	if cls.is_empty():
		return {"ok": false, "code": "choice_invalid", "args": ["class"]}
	var levels: Array = s["levels"]
	var die := Store.i(rs.klass(cls).get("hd", 8), 8) if rs != null else 8
	var entry := {"class": cls}
	var undo := {}
	if levels.is_empty():
		entry["hp"] = die
		entry["hp_how"] = "first"
	else:
		var how := str(a.get("hp_how", "avg"))
		var roll := Store.i(a.get("hp_roll", 0))
		if how == "manual" or rs == null:
			entry["hp"] = roll if how in ["roll", "manual", "max"] else CharCalc.hp_avg(die)
		else:
			# validated before (helper on); free mode keeps what was typed
			var hp := rs.adapter.hp_level(die, how, roll, {"hp_max": true})
			entry["hp"] = int(hp["value"]) if bool(hp["ok"]) else roll
		entry["hp_how"] = how if how in ["avg", "roll", "max", "manual"] else "avg"
	var class_level := 1
	for row: Variant in levels:
		if row is Dictionary and str((row as Dictionary).get("class", "")) == cls:
			class_level += 1
	var changed: Array = ["sheet.levels"]
	var sub := str(a.get("subclass", ""))
	if not sub.is_empty():
		undo["subclass"] = (s["subclasses"] as Dictionary).get(cls, null)
		s["subclasses"][cls] = sub
		changed.append("sheet.subclasses")
	if a.get("asi") is Dictionary and not (a["asi"] as Dictionary).is_empty():
		var inc := {}
		for ab: Variant in a["asi"]:
			if Store.i(a["asi"][ab]) != 0:
				inc[str(ab)] = Store.i(a["asi"][ab])
		(s["asi"] as Array).append({"at": class_level, "class": cls, "inc": inc})
		undo["asi"] = true
		changed.append("sheet.asi")
	if a.get("feat") is Dictionary and not str((a["feat"] as Dictionary).get("ref", "")).is_empty():
		var fd: Dictionary = a["feat"]
		(s["feats"] as Array).append({"ref": str(fd["ref"]), "from": "level:%d" % class_level, "class": cls,
			"choices": (fd.get("choices", {}) as Dictionary).duplicate(true) if fd.get("choices") is Dictionary else {}})
		undo["feat"] = true
		changed.append("sheet.feats")
	if a.get("choices") is Dictionary and not (a["choices"] as Dictionary).is_empty():
		var prev := {}
		for id: Variant in a["choices"]:
			prev[str(id)] = (s["choices"] as Dictionary).get(str(id), null)
			_put_choice(s, str(id), a["choices"][id])
		undo["choices"] = prev
		changed.append("sheet.choices")
	# the class's level_up_one swap budget (2.8 (6))
	undo["swaps"] = (s["swaps"] as Dictionary).get(cls, null)
	if rs != null:
		_grant(s, rs, cls, "level_up")
	var sp: Variant = a.get("spells", {})
	if sp is Dictionary:
		var removed: Array = []
		for r: Variant in _list((sp as Dictionary).get("remove")):
			var key := _spell_key(r, cls)
			var idx := _find_spell(s, key[0], key[1])
			if idx >= 0:
				var row: Dictionary = s["spells"][idx]
				removed.append(row.duplicate(true))
				(s["spells"] as Array).remove_at(idx)
				_consume_if(s, rs, key[1], key[0])
		var added: Array = []
		for r2: Variant in _list((sp as Dictionary).get("add")):
			var row2 := _spell_row(r2, cls)
			if rs != null and not (r2 is Dictionary and (r2 as Dictionary).has("state")) and not str(row2["ref"]).is_empty():
				# as add_spell: known for known casters and cantrips, prepared for preparing casters
				row2["state"] = _default_state(rs, str(row2["ref"]), str(row2["class"]))
			if not str(row2["ref"]).is_empty() and _find_spell(s, str(row2["ref"]), str(row2["class"])) < 0:
				(s["spells"] as Array).append(row2)
				added.append([row2["ref"], row2["class"]])
		if not removed.is_empty() or not added.is_empty():
			undo["spells_removed"] = removed
			undo["spells_added"] = added
			changed.append("sheet.spells")
	changed.append("sheet.swaps")
	entry["undo"] = undo
	levels.append(entry)
	return {"changed": changed, "result": {"level": levels.size(), "class_level": class_level, "hp": entry["hp"]}}


static func _remove_last_level(d: Dictionary, rs: RuleSet) -> Dictionary:
	var s := _sheet(d)
	var levels: Array = s["levels"]
	if levels.is_empty():
		return {"ok": false, "code": "choice_invalid", "args": ["level"]}
	var entry: Dictionary = levels.pop_back() if levels[-1] is Dictionary else {}
	var cls := str(entry.get("class", ""))
	var class_level := 1
	for row: Variant in levels:
		if row is Dictionary and str((row as Dictionary).get("class", "")) == cls:
			class_level += 1
	var undo: Dictionary = entry.get("undo", {}) if entry.get("undo") is Dictionary else {}
	if undo.has("subclass"):
		if undo["subclass"] == null:
			(s["subclasses"] as Dictionary).erase(cls)
		else:
			s["subclasses"][cls] = undo["subclass"]
	elif rs != null and class_level - 1 < Store.i(rs.klass(cls).get("subclass_level", 3), 3):
		(s["subclasses"] as Dictionary).erase(cls)
	# the ASI or feat taken at this class level
	var asi: Array = s["asi"]
	for i in range(asi.size() - 1, -1, -1):
		if asi[i] is Dictionary and str(asi[i].get("class", "")) == cls and Store.i(asi[i].get("at", 0)) == class_level:
			asi.remove_at(i)
			break
	var feats: Array = s["feats"]
	for i in range(feats.size() - 1, -1, -1):
		if feats[i] is Dictionary and str(feats[i].get("from", "")) == "level:%d" % class_level and str(feats[i].get("class", cls)) == cls:
			feats.remove_at(i)
			break
	if undo.get("choices") is Dictionary:
		for id: Variant in undo["choices"]:
			if undo["choices"][id] == null:
				(s["choices"] as Dictionary).erase(id)
			else:
				s["choices"][id] = undo["choices"][id]
	for k: Variant in _list(undo.get("spells_added")):
		var idx := _find_spell(s, str(k[0]), str(k[1]))
		if idx >= 0:
			(s["spells"] as Array).remove_at(idx)
	for row: Variant in _list(undo.get("spells_removed")):
		(s["spells"] as Array).append(row)
	if undo.has("swaps"):
		if undo["swaps"] == null:
			(s["swaps"] as Dictionary).erase(cls)
		else:
			s["swaps"][cls] = undo["swaps"]
	return {"changed": ["sheet.levels", "sheet.subclasses", "sheet.asi", "sheet.feats", "sheet.choices", "sheet.spells", "sheet.swaps"],
		"result": {"level": levels.size()}}


static func _set_subclass(d: Dictionary, a: Dictionary) -> Dictionary:
	var s := _sheet(d)
	var cls := str(a.get("class", ""))
	var ref := str(a.get("ref", ""))
	if ref.is_empty():
		(s["subclasses"] as Dictionary).erase(cls)
	else:
		s["subclasses"][cls] = ref
	return {"changed": ["sheet.subclasses"]}


static func _set_choice(d: Dictionary, a: Dictionary) -> Dictionary:
	var s := _sheet(d)
	_put_choice(s, str(a.get("id", "")), a.get("values", []))
	return {"changed": ["sheet.choices"]}


static func _add_feat(d: Dictionary, a: Dictionary) -> Dictionary:
	var s := _sheet(d)
	var ref := str(a.get("ref", ""))
	if ref.is_empty():
		return {"ok": false, "code": "choice_invalid", "args": ["feat"]}
	var row := {"ref": ref, "from": str(a.get("from", "manual")), "choices": (a.get("choices", {}) as Dictionary).duplicate(true) if a.get("choices") is Dictionary else {}}
	if a.has("class"):
		row["class"] = str(a["class"])
	(s["feats"] as Array).append(row)
	return {"changed": ["sheet.feats"], "result": {"index": (s["feats"] as Array).size() - 1}}


static func _remove_feat(d: Dictionary, a: Dictionary) -> Dictionary:
	var s := _sheet(d)
	var feats: Array = s["feats"]
	var idx := Store.i(a.get("index", -1), -1)
	if idx < 0 and a.has("ref"):
		for i in range(feats.size() - 1, -1, -1):
			if feats[i] is Dictionary and str(feats[i].get("ref", "")) == str(a["ref"]) and (not a.has("from") or str(feats[i].get("from", "")) == str(a["from"])):
				idx = i
				break
	if idx < 0 or idx >= feats.size():
		return {"ok": false, "code": "choice_invalid", "args": ["feat"]}
	feats.remove_at(idx)
	return {"changed": ["sheet.feats"]}


static func _add_spell(d: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	var s := _sheet(d)
	var row := _spell_row(a, str(a.get("class", "")))
	if str(row["ref"]).is_empty() and str(row["name"]).is_empty():
		return {"ok": false, "code": "choice_invalid", "args": ["spell"]}
	if not a.has("state") and rs != null and not str(row["ref"]).is_empty():
		row["state"] = _default_state(rs, str(row["ref"]), str(row["class"]))
	var idx := _find_spell(s, str(row["ref"]), str(row["class"])) if not str(row["ref"]).is_empty() else -1
	if idx >= 0:
		s["spells"][idx]["state"] = row["state"]
	else:
		(s["spells"] as Array).append(row)
	return {"changed": ["sheet.spells"]}


## Prepared for preparing casters, known for known casters and cantrips, spellbook for a 2014 wizard's levelled spells.
static func _default_state(rs: RuleSet, ref: String, cls: String) -> String:
	var lv := Store.i(rs.spell(ref).get("level", 0))
	if lv == 0:
		return "known"
	var cast := rs.cast_of(cls)
	if rs.edition == "2014" and not bool(cast.get("prepares", false)):
		return "known"
	return "prepared"


static func _set_spell_state(orig: Dictionary, d: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	var s := _sheet(d)
	var idx := _find_spell(s, str(a.get("ref", "")), str(a.get("class", "")))
	if idx < 0:
		return {"ok": false, "code": "choice_invalid", "args": [str(a.get("ref", ""))]}
	if bool(a.get("_helper", false)) and rs != null:
		var sw := CharValidate.swap_check(orig, rs, CharCalc.derive(orig, rs), str(a.get("ref", "")), str(a.get("class", "")), str(a.get("state", "")))
		if bool(sw["consume"]):
			_consume(s, str(a.get("class", "")), str(sw["what"]))
	s["spells"][idx]["state"] = str(a.get("state", "prepared"))
	return {"changed": ["sheet.spells", "sheet.swaps"]}


static func _remove_spell(orig: Dictionary, d: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	var s := _sheet(d)
	var idx := _find_spell(s, str(a.get("ref", "")), str(a.get("class", "")))
	if idx < 0:
		return {"ok": false, "code": "choice_invalid", "args": [str(a.get("ref", ""))]}
	if bool(a.get("_helper", false)) and rs != null:
		var sw := CharValidate.swap_check(orig, rs, CharCalc.derive(orig, rs), str(a.get("ref", "")), str(a.get("class", "")), "")
		if bool(sw["consume"]):
			_consume(s, str(a.get("class", "")), str(sw["what"]))
	(s["spells"] as Array).remove_at(idx)
	return {"changed": ["sheet.spells", "sheet.swaps"]}


static func _add_item(d: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	var s := _sheet(d)
	var ref := str(a.get("ref", ""))
	if not ref.is_empty() and rs != null and not (ref.begins_with("item:") or ref.begins_with("magic_item:")):
		var r := rs.item_ref(ref)
		ref = r if not r.is_empty() else ref
	if ref.is_empty() and str(a.get("name", "")).strip_edges().is_empty():
		return {"ok": false, "code": "choice_invalid", "args": ["item"]}
	var item := {"uid": new_uid(s["items"]), "ref": ref, "base": str(a.get("base", "")), "plus": Store.i(a.get("plus", 0)),
		"name": str(a.get("name", "")), "qty": maxi(1, Store.i(a.get("qty", 1), 1)), "equipped": bool(a.get("equipped", false)),
		"attuned": bool(a.get("attuned", false)), "effects": (a.get("effects", []) as Array).duplicate(true) if a.get("effects") is Array else [],
		"charges": {"max": 0, "used": 0}, "weight": Store.f(a.get("weight", 0.0)), "notes": str(a.get("notes", ""))}
	(s["items"] as Array).append(item)
	return {"changed": ["sheet.items"], "result": {"uid": item["uid"]}}


const ITEM_KEYS := ["equipped", "attuned", "qty", "plus", "base", "effects", "notes", "name", "weight", "charges"]


static func _update_item(d: Dictionary, a: Dictionary) -> Dictionary:
	var s := _sheet(d)
	var idx := _find_item(s, str(a.get("uid", "")))
	if idx < 0:
		return {"ok": false, "code": "choice_invalid", "args": [str(a.get("uid", ""))]}
	var item: Dictionary = s["items"][idx]
	for k: String in ITEM_KEYS:
		if a.has(k):
			var v: Variant = a[k]
			match k:
				"equipped", "attuned":
					item[k] = bool(v)
				"qty":
					item[k] = maxi(0, Store.i(v))
				"plus":
					item[k] = Store.i(v)
				"weight":
					item[k] = Store.f(v)
				"effects", "charges":
					item[k] = v.duplicate(true) if (v is Array or v is Dictionary) else item.get(k)
				_:
					item[k] = str(v)
	return {"changed": ["sheet.items"]}


static func _remove_item(d: Dictionary, a: Dictionary) -> Dictionary:
	var s := _sheet(d)
	var idx := _find_item(s, str(a.get("uid", "")))
	if idx < 0:
		return {"ok": false, "code": "choice_invalid", "args": [str(a.get("uid", ""))]}
	(s["items"] as Array).remove_at(idx)
	return {"changed": ["sheet.items"]}


static func _starting_equipment(d: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	if rs == null:
		return {"ok": false, "code": "rules_missing", "args": [""]}
	var eq := starting_items(d, rs, a)
	if not bool(eq["ok"]):
		return {"ok": false, "code": "choice_invalid", "args": [str(eq["error"])]}
	var s := _sheet(d)
	for it: Dictionary in eq["items"]:
		(s["items"] as Array).append({"uid": new_uid(s["items"]), "ref": it["ref"], "base": "", "plus": 0, "name": "", "qty": it["qty"],
			"equipped": false, "attuned": false, "effects": [], "charges": {"max": 0, "used": 0}, "weight": 0.0, "notes": ""})
	return {"changed": ["sheet.items"], "result": {"gp": eq["gp"], "items": (eq["items"] as Array).size()}}


## The items and gold of a starting-equipment choice, without changing anything.
## -> {ok, items: [{ref, qty}], gp, error (translated text naming the missing choice)}
static func starting_items(doc: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	var s := CharCalc.sheet_of(doc)
	var items: Array = []
	var gp := 0
	var cls := str(a.get("class_ref", ""))
	if cls.is_empty():
		var lv: Array = s.get("levels", []) if s.get("levels") is Array else []
		cls = str((lv[0] as Dictionary).get("class", "")) if not lv.is_empty() and lv[0] is Dictionary else ""
	var picks: Dictionary = a.get("picks", {}) if a.get("picks") is Dictionary else {}
	if a.get("class") is Dictionary:
		var r := _equip_part(doc, rs, rs.klass(cls).get("equip", {}), a["class"], picks, "class")
		if not bool(r["ok"]):
			return r
		items.append_array(r["items"])
		gp += int(r["gp"])
	if a.get("background") is Dictionary:
		var bref := str(_d(s.get("background")).get("ref", ""))
		var r2 := _equip_part(doc, rs, rs.background(bref).get("equip", {}), a["background"], picks, "background")
		if not bool(r2["ok"]):
			return r2
		items.append_array(r2["items"])
		gp += int(r2["gp"])
	return {"ok": true, "items": items, "gp": gp, "error": ""}


static func _equip_part(doc: Dictionary, rs: RuleSet, equip: Variant, sel: Dictionary, picks: Dictionary, scope: String) -> Dictionary:
	var eq: Dictionary = equip if equip is Dictionary else {}
	var fail := func(what: String) -> Dictionary: return {"ok": false, "items": [], "gp": 0, "error": I18n.t("starting equipment: %s") % what}
	var items: Array = []
	var gp := 0
	if sel.has("wealth"):
		var w: Dictionary = eq.get("wealth", {}) if eq.get("wealth") is Dictionary else {}
		var amount := Store.i(sel["wealth"])
		if not w.is_empty():
			var m := RegEx.create_from_string("^(\\d+)d(\\d+)$").search(str(w.get("dice", "")))
			var mul := Store.i(w.get("mul", 1), 1)
			if m != null and (amount < m.get_string(1).to_int() * mul or amount > m.get_string(1).to_int() * m.get_string(2).to_int() * mul):
				return fail.call(I18n.t("starting wealth"))
		return {"ok": true, "items": [], "gp": maxi(0, amount), "error": ""}
	if eq.get("options") is Array:
		var opt: Dictionary = {}
		for o: Variant in eq["options"]:
			if o is Dictionary and str((o as Dictionary).get("id", "")) == str(sel.get("option", "")):
				opt = o
		if opt.is_empty():
			return fail.call(I18n.t("option"))
		var r := _equip_items(doc, rs, _list(opt.get("items")), picks, scope)
		if not bool(r["ok"]):
			return fail.call(str(r["error"]))
		items.append_array(r["items"])
		gp += Store.i(opt.get("gp", 0))
	elif eq.get("groups") is Array:
		var chosen: Dictionary = sel.get("groups", {}) if sel.get("groups") is Dictionary else {}
		for g: Variant in eq["groups"]:
			if not (g is Dictionary):
				continue
			var gid := str((g as Dictionary).get("id", ""))
			var alts: Array = _list((g as Dictionary).get("from"))
			var idx := Store.i(chosen.get(gid, -1), -1)
			if alts.size() == 1:
				idx = 0
			if idx < 0 or idx >= alts.size():
				return fail.call(gid)
			var r2 := _equip_items(doc, rs, _list(alts[idx]), picks, scope)
			if not bool(r2["ok"]):
				return fail.call(str(r2["error"]))
			items.append_array(r2["items"])
		var r3 := _equip_items(doc, rs, _list(eq.get("fixed")), picks, scope)
		if not bool(r3["ok"]):
			return fail.call(str(r3["error"]))
		items.append_array(r3["items"])
		gp += Store.i(eq.get("gp", 0))
	return {"ok": true, "items": items, "gp": gp, "error": ""}


static func _equip_items(doc: Dictionary, rs: RuleSet, list: Array, picks: Dictionary, scope: String) -> Dictionary:
	var out: Array = []
	for it: Variant in list:
		if not (it is Dictionary):
			continue
		var e: Dictionary = it
		var n := maxi(1, Store.i(e.get("n", 1), 1))
		if e.has("ref"):
			out.append({"ref": rs.item_ref(str(e["ref"])), "qty": n})
			continue
		var pid := str(e.get("pick", ""))
		var vals: Array = []
		if e.has("same_as"):
			vals = RuleEffects.chosen(CharCalc.sheet_of(doc), str(e["same_as"]))
		else:
			var v: Variant = picks.get(pid, picks.get("equip:%s:%s" % [scope, pid], null))
			if v is Array:
				vals = v
			elif v != null and not str(v).is_empty():
				vals = [v] if n == 1 else []
				if n > 1:
					for i in n:
						vals.append(v)
		if vals.is_empty():
			return {"ok": false, "error": pid}
		var from := rs.list_values(e.get("from", [])) if e.has("from") else []
		if e.has("same_as"):
			vals = [vals[0]]
		elif vals.size() != n:
			return {"ok": false, "error": pid}
		for v2: Variant in vals:
			if not from.is_empty() and not (str(v2) in from):
				return {"ok": false, "error": pid}
			var ref := rs.item_ref(str(v2))
			out.append({"ref": ref if not ref.is_empty() else "item:" + str(v2), "qty": 1 if not e.has("same_as") else n})
	return {"ok": true, "items": out, "error": ""}


static func _set_override(d: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	var s := _sheet(d)
	var key := str(a.get("key", ""))
	if key.is_empty():
		return {"ok": false, "code": "choice_invalid", "args": ["key"]}
	if a.get("value") == null:
		(s["overrides"] as Dictionary).erase(key)
		return {"changed": ["sheet.overrides"]}
	var der := CharCalc.derive(d, rs)
	s["overrides"][key] = {"value": a["value"], "rule": CharCalc.rule_value(der, key), "origin": "manual", "mode": "pin",
		"note": str(a.get("note", "")), "at": int(Time.get_unix_time_from_system())}
	return {"changed": ["sheet.overrides"]}


## {event: "long_rest" | "level_up", class?}: long_rest_one classes get one replacement after a long rest, level_up_one
## classes one per level gained (granted by add_level itself; this entry point is for the level-up assistant / rests).
static func _grant_swaps(d: Dictionary, rs: RuleSet, a: Dictionary) -> Dictionary:
	if rs == null:
		return {"changed": []}
	var s := _sheet(d)
	var ev := str(a.get("event", "long_rest"))
	var only := str(a.get("class", ""))
	for cls: Variant in CharCalc.class_levels(d):
		if only.is_empty() or str(cls) == only:
			_grant(s, rs, str(cls), ev)
	return {"changed": ["sheet.swaps"]}


static func _grant(s: Dictionary, rs: RuleSet, cls: String, ev: String) -> void:
	if rs.cast_of(cls).is_empty():
		return
	var want := "long_rest_one" if ev == "long_rest" else "level_up_one"
	for what: String in ["spells", "cantrips"]:
		if rs.swap_mode(cls, what) == want:
			if not (s["swaps"].get(cls) is Dictionary):
				s["swaps"][cls] = {}
			s["swaps"][cls][what] = 1


static func _consume(s: Dictionary, cls: String, what: String) -> void:
	if s["swaps"].get(cls) is Dictionary:
		s["swaps"][cls][what] = maxi(0, Store.i(s["swaps"][cls].get(what, 0)) - 1)


## Inside add_level: removing a spell uses the fresh level-up swap when there is one.
static func _consume_if(s: Dictionary, rs: RuleSet, cls: String, ref: String) -> void:
	if rs == null:
		return
	var what := "cantrips" if Store.i(rs.spell(ref).get("level", 0)) == 0 else "spells"
	if s["swaps"].get(cls) is Dictionary and Store.i(s["swaps"][cls].get(what, 0)) > 0:
		_consume(s, cls, what)

# ================================================================ helpers

## A new item uid that is unique in the list (from the random part of Store.new_id; its first characters are a
## timestamp that changes only about once a second).
static func new_uid(items: Array) -> String:
	var used := {}
	for it: Variant in items:
		if it is Dictionary:
			used[str((it as Dictionary).get("uid", ""))] = true
	var uid := "i" + Store.new_id().substr(8, 6)
	while used.has(uid):
		uid = "i" + Store.new_id().substr(8, 6)
	return uid


static func _put_choice(s: Dictionary, id: String, values: Variant) -> void:
	if id.is_empty():
		return
	var vals: Array = (values as Array).duplicate() if values is Array else ([values] if values != null and not str(values).is_empty() else [])
	if vals.is_empty():
		(s["choices"] as Dictionary).erase(id)
	else:
		s["choices"][id] = vals.map(func(v: Variant) -> String: return str(v))


static func _erase_choices(s: Dictionary, prefix: String) -> void:
	if prefix.ends_with("::"):
		return
	for k: Variant in (s["choices"] as Dictionary).keys():
		if str(k).begins_with(prefix):
			(s["choices"] as Dictionary).erase(k)


static func _spell_key(r: Variant, cls: String) -> Array:
	if r is Dictionary:
		return [str((r as Dictionary).get("ref", "")), str((r as Dictionary).get("class", cls))]
	return [str(r), cls]


static func _spell_row(r: Variant, cls: String) -> Dictionary:
	if r is Dictionary:
		var d: Dictionary = r
		return {"ref": str(d.get("ref", "")), "name": str(d.get("name", "")), "class": str(d.get("class", cls)),
			"state": str(d.get("state", "prepared")), "src": str(d.get("src", "class")), "note": str(d.get("note", ""))}
	return {"ref": str(r), "name": "", "class": cls, "state": "prepared", "src": "class", "note": ""}


static func _find_spell(s: Dictionary, ref: String, cls: String) -> int:
	var spells: Array = s["spells"]
	for i in spells.size():
		if spells[i] is Dictionary and str(spells[i].get("ref", "")) == ref and str(spells[i].get("class", "")) == cls:
			return i
	return -1


static func _find_item(s: Dictionary, uid: String) -> int:
	var items: Array = s["items"]
	for i in items.size():
		if items[i] is Dictionary and str(items[i].get("uid", "")) == uid:
			return i
	return -1


static func _list(v: Variant) -> Array:
	return v if v is Array else []


static func _d(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}
