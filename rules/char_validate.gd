class_name CharValidate
extends RefCounted
## Strict validation (design 2.7, 2.8): issues of a character, of an action before CharBuild applies it, and the
## deviations (overrides) shown as markers. Pure and static.
##
## An issue: {sev: error|warn|info|deviation, code, key, msg (English I18n key, MSG[code]), args: [], fix: {action, args}}.
## Show it with text(issue): the key is translated first, then formatted. With the helper on, CharBuild refuses an action
## that adds an `error`; warnings are allowed but shown.

const MSG := {
	"ability_over_max": "%s is above the maximum of %s.",
	"point_buy_over": "Point buy: %s of %s points spent.",
	"point_buy_range": "Point buy: %s must be between %s and %s.",
	"standard_array_mismatch": "The scores are not the standard array (%s).",
	"mc_prereq": "Multiclassing into %s needs %s.",
	"subclass_level": "%s chooses a subclass at level %s.",
	"subclass_wrong_class": "%s is not a subclass of %s.",
	"asi_not_at_level": "%s has no ability score improvement at level %s.",
	"feat_prereq": "%s: prerequisite not met (%s).",
	"feat_repeat": "%s can only be taken once.",
	"option_prereq": "%s: prerequisite not met (%s).",
	"option_repeat": "%s can only be taken once.",
	"choice_missing": "Open choice: %s.",
	"choice_invalid": "Invalid choice: %s.",
	"choice_legacy": "From before the sheet existed: %s – choose now?",
	"spell_not_on_list": "%s is not on the %s spell list.",
	"spell_level_too_high": "%s is too high a level for %s.",
	"too_many_prepared": "%s: %s of %s prepared spells.",
	"too_many_cantrips": "%s: %s of %s cantrips.",
	"too_many_known": "%s: %s of %s known spells.",
	"slots_overused": "Level %s spell slots: %s of %s used.",
	"attunement_over": "%s of %s attuned items.",
	"attune_not_required": "%s does not need attunement.",
	"armor_unproficient": "Not proficient with %s: disadvantage on Strength and Dexterity tests, no spellcasting.",
	"shield_unproficient": "Not proficient with shields: no Armor Class bonus from the shield.",
	"level_mismatch": "The old level was %s, the classes add up to %s.",
	"hp_roll_out_of_range": "A hit point roll must be between 1 and %s.",
	"hp_max_not_allowed": "Maximum hit points on a level-up need the campaign house rule.",
	"unknown_ref": "Not in the rules package: %s.",
	"swap_not_allowed": "%s: no replacement left (%s).",
	"attune_class": "%s can only be attuned by %s.",
	"plus_invalid": "%s: +%s is not available.",
	"rules_missing": "The rules package “%s” is not installed – the rules helper is unavailable.",
	"rules_updated": "Rules package updated to %s.",
	"pin_released": "Follows the rules now: %s.",
	"deviation": "%s: rule value %s · own value %s.",
	"free_class": "%s is not in the rules package (free class).",
	"helper_locked": "Turn the rules helper off to change this value.",
	"helper_errors": "The rules helper cannot be switched on while the character breaks rules.",
}

## Swap-mode reasons for swap_not_allowed (translated as their own keys).
const SWAP_TEXT := {
	"level_up_one": "one replacement per level-up",
	"long_rest_one": "one replacement after a long rest",
	"never": "cannot be replaced",
}

const ABILITY_NAMES := {"str": "Strength", "dex": "Dexterity", "con": "Constitution", "int": "Intelligence", "wis": "Wisdom",
	"cha": "Charisma"}


## An issue record.
static func issue(sev: String, code: String, key: String, args: Array = [], fix: Dictionary = {}) -> Dictionary:
	return {"sev": sev, "code": code, "key": key, "msg": str(MSG.get(code, code)), "args": args, "fix": fix}


## Display text of an issue in the UI language (translate the key, then format).
static func text(iss: Dictionary) -> String:
	var t := I18n.t(str(iss.get("msg", "")))
	var args: Array = iss.get("args", []) if iss.get("args") is Array else []
	var n := t.count("%s") + t.count("%d")
	if n == 0:
		return t
	var use: Array = []
	for i in n:
		use.append(str(args[i]) if i < args.size() else "")
	return t.replace("%d", "%s") % use


## Translated ability name ("str" → "Stärke").
static func ability_label(a: String) -> String:
	return I18n.t(str(ABILITY_NAMES.get(a, a)))


## True when a list of issues contains an error.
static func has_error(issues: Array) -> bool:
	for i: Variant in issues:
		if i is Dictionary and str((i as Dictionary).get("sev", "")) == "error":
			return true
	return false


static func errors_of(issues: Array) -> Array:
	return issues.filter(func(i: Variant) -> bool: return i is Dictionary and str((i as Dictionary).get("sev", "")) == "error")

# ================================================================ full check

## Every issue of a character (2.7) – derived must be CharCalc.derive(doc, rs) (it calls this at its end).
static func check(doc: Dictionary, rs: RuleSet, derived: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var sheet := CharCalc.sheet_of(doc)
	var rules_id := str(sheet.get("rules", ""))
	for f: Variant in _arr(sheet.get("classes_free")):
		if f is Dictionary:
			out.append(issue("info", "free_class", "classes_free.%s" % str((f as Dictionary).get("name", "")), [str((f as Dictionary).get("name", ""))]))
	if rs == null:
		if not rules_id.is_empty():
			out.append(issue("info", "rules_missing", "rules", [RuleSets.known_title(rules_id)]))
		out.append_array(_deviation_issues(doc, derived))
		return out
	var rv := str(sheet.get("rules_version", ""))
	if not rv.is_empty() and not rs.version.is_empty() and rv != rs.version:
		out.append(issue("info", "rules_updated", "rules_version", [rs.version]))
	_check_abilities(out, sheet, rs, derived)
	_check_classes(out, sheet, rs, derived)
	_check_feats(out, doc, rs, derived)
	_check_choices(out, sheet, rs, derived)
	_check_spells(out, sheet, rs, derived)
	_check_items(out, sheet, rs, derived)
	_check_identity(out, sheet, rs)
	out.append_array(_deviation_issues(doc, derived))
	return out


static func _check_abilities(out: Array[Dictionary], sheet: Dictionary, rs: RuleSet, derived: Dictionary) -> void:
	var abl: Dictionary = derived.get("abilities", {})
	for a: String in CharCalc.ABILITIES:
		var row: Dictionary = abl.get(a, {})
		if bool(row.get("over", false)):
			out.append(issue("error", "ability_over_max", "ability." + a, [ability_label(a), int(row.get("cap", 20))],
				{"action": "set_helper", "args": {"on": false}}))
	var base: Dictionary = sheet.get("abilities_base", {}) if sheet.get("abilities_base") is Dictionary else {}
	match str(sheet.get("abilities_method", "manual")):
		"point_buy":
			var pbr := point_buy(base, rs)
			for e: Dictionary in pbr["errors"]:
				if str(e["code"]) == "point_buy_range":
					out.append(issue("error", "point_buy_range", "abilities_base." + str(e["ability"]),
						[ability_label(str(e["ability"])), e["min"], e["max"]]))
				else:
					out.append(issue("error", "point_buy_over", "abilities_base", [pbr["spent"], pbr["budget"]]))
		"standard":
			var sa := standard_array(base, rs)
			if not bool(sa["ok"]):
				out.append(issue("error", "standard_array_mismatch", "abilities_base", [", ".join(PackedStringArray(sa["array"]))]))
		"roll":
			var rolls: Array = _arr(sheet.get("abilities_rolls"))
			if not rolls.is_empty() and not rolls_match(base, rolls):
				out.append(issue("error", "choice_invalid", "abilities_base", [I18n.t("rolled ability scores")]))
	# 2024 background increase: +2/+1 or +1/+1/+1 among the background's three abilities
	var bg: Dictionary = sheet.get("background", {}) if sheet.get("background") is Dictionary else {}
	var asi: Dictionary = bg.get("asi", {}) if bg.get("asi") is Dictionary else {}
	if rs.edition == "2024" and not asi.is_empty() and not bool(sheet.get("abilities_final", false)):
		if not background_asi_ok(asi, rs.background(str(bg.get("ref", ""))), bg.get("ref", "") == ""):
			out.append(issue("error", "choice_invalid", "background.asi", [I18n.t("background ability increase")]))


## +2/+1 or +1/+1/+1, only among the background's three abilities (a free background: any abilities).
static func background_asi_ok(asi: Dictionary, bd: Dictionary, free: bool) -> bool:
	var vals: Array = []
	var allowed: Array = _arr(bd.get("abilities"))
	for a: Variant in asi:
		var v := Store.i(asi[a])
		if v == 0:
			continue
		if not free and not allowed.is_empty() and not (str(a) in allowed):
			return false
		vals.append(v)
	vals.sort()
	return vals == [1, 2] or vals == [1, 1, 1]


## Rolled scores: every base score is one of the roll sums, each used once.
static func rolls_match(base: Dictionary, rolls: Array) -> bool:
	var sums: Array = []
	for r: Variant in rolls:
		if r is Array:
			var vals: Array = (r as Array).map(func(x: Variant) -> int: return Store.i(x))
			vals.sort()
			var t := 0
			for i in range(maxi(0, vals.size() - 3), vals.size()):
				t += int(vals[i])
			sums.append(t)
		else:
			sums.append(Store.i(r))
	var scores: Array = []
	for a: String in CharCalc.ABILITIES:
		scores.append(Store.i(base.get(a, 0)))
	sums.sort()
	scores.sort()
	return sums == scores


static func _check_classes(out: Array[Dictionary], sheet: Dictionary, rs: RuleSet, derived: Dictionary) -> void:
	var levels_map := {}
	var i := 0
	for row: Variant in _arr(sheet.get("levels")):
		i += 1
		if not (row is Dictionary):
			continue
		var cls := str((row as Dictionary).get("class", ""))
		levels_map[cls] = int(levels_map.get(cls, 0)) + 1
		var k := rs.klass(cls)
		if k.is_empty():
			if int(levels_map[cls]) == 1:
				out.append(issue("warn", "unknown_ref", "levels.%d" % i, [cls]))
			continue
		var how := str((row as Dictionary).get("hp_how", "avg"))
		var die := Store.i(k.get("hd", 8), 8)
		if how == "roll" and i > 1:
			var hp := Store.i((row as Dictionary).get("hp", 0))
			if hp < 1 or hp > die:
				out.append(issue("error", "hp_roll_out_of_range", "levels.%d.hp" % i, [die]))
	var subs: Dictionary = sheet.get("subclasses", {}) if sheet.get("subclasses") is Dictionary else {}
	for cls: Variant in subs:
		var sub := str(subs[cls])
		if sub.is_empty():
			continue
		var sd := rs.subclass(sub)
		var cname := rs.name_of("class", str(cls))
		if sd.is_empty():
			out.append(issue("warn", "unknown_ref", "subclasses." + str(cls), [sub]))
		elif str(sd.get("class", "")) != str(cls):
			out.append(issue("error", "subclass_wrong_class", "subclasses." + str(cls), [rs.name_of("subclass", sub), cname],
				{"action": "set_subclass", "args": {"class": str(cls), "ref": ""}}))
		elif int(levels_map.get(cls, 0)) < Store.i(rs.klass(str(cls)).get("subclass_level", 3), 3):
			out.append(issue("error", "subclass_level", "subclasses." + str(cls), [cname, Store.i(rs.klass(str(cls)).get("subclass_level", 3), 3)],
				{"action": "set_subclass", "args": {"class": str(cls), "ref": ""}}))
	var j := 0
	for a: Variant in _arr(sheet.get("asi")):
		j += 1
		if not (a is Dictionary):
			continue
		var cls2 := str((a as Dictionary).get("class", ""))
		var at := Store.i((a as Dictionary).get("at", 0))
		if not (at in CharCalc.asi_levels(rs, cls2)) or int(levels_map.get(cls2, 0)) < at:
			out.append(issue("error", "asi_not_at_level", "asi.%d" % (j - 1), [rs.name_of("class", cls2), at]))
		var inc: Dictionary = (a as Dictionary).get("inc", {}) if (a as Dictionary).get("inc") is Dictionary else {}
		var vals: Array = []
		for k2: Variant in inc:
			if Store.i(inc[k2]) != 0:
				vals.append(Store.i(inc[k2]))
		vals.sort()
		if not (vals == [2] or vals == [1, 1]):
			out.append(issue("error", "choice_invalid", "asi.%d" % (j - 1), [I18n.t("ability score improvement")]))
	if derived.is_empty():
		return


static func _check_feats(out: Array[Dictionary], doc: Dictionary, rs: RuleSet, derived: Dictionary) -> void:
	var sheet := CharCalc.sheet_of(doc)
	var levels_map := CharCalc.class_levels(doc)
	var count := {}
	for f: Variant in derived.get("feats", []):
		var ref := str((f as Dictionary).get("ref", ""))
		count[ref] = int(count.get(ref, 0)) + 1
	for ref: Variant in count:
		if int(count[ref]) > 1 and not bool(rs.feat(str(ref)).get("repeatable", false)) and not rs.feat(str(ref)).is_empty():
			out.append(issue("error", "feat_repeat", "feats." + str(ref), [rs.name_of("feat", str(ref))]))
	var i := 0
	for f: Variant in _arr(sheet.get("feats")):
		i += 1
		if not (f is Dictionary):
			continue
		var fd: Dictionary = f
		var ref := str(fd.get("ref", ""))
		if rs.feat(ref).is_empty():
			out.append(issue("warn", "unknown_ref", "feats.%d" % (i - 1), [ref]))
			continue
		var from := str(fd.get("from", "manual"))
		var at_level := int(derived.get("level", 1))
		if from.begins_with("level:"):
			var cl := from.substr(6).to_int()
			var cls := str(fd.get("class", ""))
			if cls.is_empty() and levels_map.size() == 1:
				cls = str(levels_map.keys()[0])
			if not (cl in CharCalc.asi_levels(rs, cls)) or int(levels_map.get(cls, 0)) < cl:
				out.append(issue("error", "asi_not_at_level", "feats.%d" % (i - 1), [rs.name_of("class", cls), cl]))
			at_level = _char_level_at(sheet, cls, cl)
		var fa := feat_allowed(doc, rs, derived, ref, at_level, true)
		if not bool(fa["ok"]) and str(fa["reason"]) == "prereq":
			out.append(issue("error", "feat_prereq", "feats.%d" % (i - 1), [rs.name_of("feat", ref), str(fa["text"])],
				{"action": "remove_feat", "args": {"index": i - 1}}))


static func _char_level_at(sheet: Dictionary, cls: String, class_level: int) -> int:
	var g: Variant = (RuleEffects.class_order(sheet)["gain"] as Dictionary).get(cls, [])
	if g is Array and class_level >= 1 and class_level <= (g as Array).size():
		return int(g[class_level - 1])
	return class_level


static func _check_choices(out: Array[Dictionary], sheet: Dictionary, rs: RuleSet, derived: Dictionary) -> void:
	var chosen_all: Dictionary = sheet.get("choices", {}) if sheet.get("choices") is Dictionary else {}
	for cp: Dictionary in derived.get("choices", []):
		var id := str(cp["id"])
		if not chosen_all.has(id):
			continue
		var vals: Array = chosen_all[id] if chosen_all[id] is Array else [chosen_all[id]]
		var from: Array = (cp.get("from", []) as Array).map(func(x: Variant) -> String: return str(x)) if cp.get("from") is Array else []
		var bad := vals.size() > int(cp["n"])
		var seen := {}
		# an expertise list is narrowed to the trained skills: empty means nothing is allowed
		var listed := not from.is_empty() or str(cp.get("kind", "")) == "expertise"
		# option lists: options left out for a reason (prerequisite, already taken) get their own issue
		var blocked := {}
		for b: Variant in _arr(cp.get("blocked")):
			if b is Dictionary:
				blocked[str((b as Dictionary).get("value", ""))] = b
		for v: Variant in vals:
			var again := seen.has(str(v)) and not bool(cp.get("same", false)) and not bool(rs.feature(str(v)).get("repeatable", false))
			if blocked.has(str(v)) and not again:
				var b2: Dictionary = blocked[str(v)]
				var rest: Array = vals.filter(func(x: Variant) -> bool: return str(x) != str(v))
				var code := "option_repeat" if str(b2.get("reason", "")) == "repeat" else "option_prereq"
				var args: Array = [rs.name_of("feature", str(v))]
				if code == "option_prereq":
					args.append(str(b2.get("text", "")))
				out.append(issue("error", code, "choices.%s.%s" % [id, str(v)], args, {"action": "set_choice", "args": {"id": id, "values": rest}}))
			elif again or (listed and not (str(v) in from)):
				bad = true
			seen[str(v)] = true
		if bad:
			out.append(issue("error", "choice_invalid", "choices." + id, [id], {"action": "set_choice", "args": {"id": id, "values": []}}))
	for o: Dictionary in derived.get("choices_open", []):
		if bool(o.get("legacy", false)):
			out.append(issue("info", "choice_legacy", "choices." + str(o["id"]), [str(o.get("label", o["id"]))]))
		else:
			out.append(issue("warn", "choice_missing", "choices." + str(o["id"]), [str(o.get("label", o["id"]))]))


static func _check_spells(out: Array[Dictionary], sheet: Dictionary, rs: RuleSet, derived: Dictionary) -> void:
	var by_class := {}
	for sc: Dictionary in derived.get("spellcasting", []):
		by_class[str(sc["class"])] = sc
	var extra: Dictionary = derived.get("spells_extra", {}) if derived.get("spells_extra") is Dictionary else {}
	var counts := {}
	for s: Variant in _arr(sheet.get("spells")):
		if not (s is Dictionary):
			continue
		var sd: Dictionary = s
		var ref := str(sd.get("ref", ""))
		var cls := str(sd.get("class", ""))
		var state := str(sd.get("state", "prepared"))
		var src := str(sd.get("src", "class"))
		var row := rs.spell(ref)
		var key := "spells.%s.%s" % [cls, ref]
		if ref.is_empty():
			continue
		if row.is_empty():
			out.append(issue("warn", "unknown_ref", key, [ref]))
			continue
		if state == "always" or src != "class" or cls.is_empty():
			continue
		var sc: Dictionary = by_class.get(cls, {})
		var lv := Store.i(row.get("level", 0))
		var nm := rs.name_of("spell", ref)
		if sc.is_empty():
			out.append(issue("error", "spell_not_on_list", key, [nm, rs.name_of("class", cls)], {"action": "remove_spell", "args": {"ref": ref, "class": cls}}))
			continue
		if not (ref in rs.spell_list(cls)) and not (ref in _arr(extra.get(cls))):
			out.append(issue("error", "spell_not_on_list", key, [nm, rs.name_of("class", cls)], {"action": "remove_spell", "args": {"ref": ref, "class": cls}}))
		elif lv > 0 and lv > int(sc["max_level"]):
			out.append(issue("error", "spell_level_too_high", key, [nm, rs.name_of("class", cls)], {"action": "remove_spell", "args": {"ref": ref, "class": cls}}))
		if not counts.has(cls):
			counts[cls] = {"cantrips": 0, "prepared": 0, "known": 0}
		if lv == 0:
			counts[cls]["cantrips"] += 1
		elif state == "prepared":
			counts[cls]["prepared"] += 1
		elif state == "known":
			counts[cls]["known"] += 1
	for cls: Variant in counts:
		var sc: Dictionary = by_class.get(cls, {})
		if sc.is_empty():
			continue
		var c: Dictionary = counts[cls]
		var cn := rs.name_of("class", str(cls))
		if int(c["cantrips"]) > int(sc["cantrips_max"]):
			out.append(issue("error", "too_many_cantrips", "spells." + str(cls), [cn, c["cantrips"], sc["cantrips_max"]]))
		if int(sc["prepared_max"]) >= 0 and int(c["prepared"]) > int(sc["prepared_max"]):
			out.append(issue("error", "too_many_prepared", "spells." + str(cls), [cn, c["prepared"], sc["prepared_max"]]))
		if int(sc["known_max"]) >= 0 and int(c["known"]) > int(sc["known_max"]):
			out.append(issue("error", "too_many_known", "spells." + str(cls), [cn, c["known"], sc["known_max"]]))
	for sl: Dictionary in derived.get("slots", []):
		if int(sl["used"]) > int(sl["max"]):
			out.append(issue("error", "slots_overused", "slots.%d" % int(sl["level"]), [sl["level"], sl["used"], sl["max"]]))
	var pact: Dictionary = derived.get("pact", {})
	if int(pact.get("used", 0)) > int(pact.get("max", 0)):
		out.append(issue("error", "slots_overused", "pact", [pact.get("level", 0), pact.get("used", 0), pact.get("max", 0)]))


static func _check_items(out: Array[Dictionary], sheet: Dictionary, rs: RuleSet, derived: Dictionary) -> void:
	var att: Dictionary = derived.get("attunement", {})
	if int(att.get("used", 0)) > int(att.get("max", 3)):
		out.append(issue("error", "attunement_over", "attunement", [att["used"], att["max"]]))
	var profs: Dictionary = derived.get("profs", {})
	var armor_p: Array = profs.get("armor", [])
	for it: Variant in _arr(sheet.get("items")):
		if not (it is Dictionary):
			continue
		var item: Dictionary = it
		var uid := str(item.get("uid", ""))
		var key := "items." + uid
		var ref := str(item.get("ref", ""))
		var data := RuleEffects.item_data(item, rs)
		var nm := str(item.get("name", "")) if not str(item.get("name", "")).is_empty() else rs.name_of("item", ref)
		if not ref.is_empty() and data.is_empty():
			out.append(issue("warn", "unknown_ref", key, [ref]))
		var ia := _item_checks(sheet, rs, item, false)
		for r: Dictionary in ia:
			out.append(issue("error", str(r["code"]), key, [nm] + (r.get("args", []) as Array),
				{"action": "update_item", "args": {"uid": uid, "attuned": false}} if str(r["code"]) != "plus_invalid" else {}))
		if bool(item.get("equipped", false)):
			var ad := CharCalc.armor_of(item, rs)
			var cat := str(ad.get("cat", ""))
			if cat == "shield" and not ("shield" in armor_p):
				# 2024: no AC from the shield; 2014: the shield counts, an untrained shield works like untrained armor
				if rs.adapter.shield_needs_training():
					out.append(issue("warn", "shield_unproficient", key, []))
				else:
					out.append(issue("warn", "armor_unproficient", key, [nm]))
			elif cat in CharCalc.ARMOR_CATS and not (cat in armor_p):
				out.append(issue("warn", "armor_unproficient", key, [nm]))


## Per-item rules: attunement only for items that need it, attune_by, +N only from the listed values.
## with_limit: also the attunement limit (counting this item). -> [{code, args}]
static func _item_checks(sheet: Dictionary, rs: RuleSet, item: Dictionary, with_limit: bool) -> Array:
	var out: Array = []
	var data := RuleEffects.item_data(item, rs)
	if bool(item.get("attuned", false)) and not data.is_empty():
		if not bool(data.get("attune", false)):
			out.append({"code": "attune_not_required"})
		else:
			var by: Array = _arr(data.get("attune_by"))
			if not by.is_empty() and not attune_by_ok(sheet, rs, by):
				out.append({"code": "attune_class", "args": [", ".join(PackedStringArray(by.map(func(b: Variant) -> String:
					return rs.name_of("class", str(b)) if not rs.klass(str(b)).is_empty() else I18n.t("a spellcaster") if str(b) == "spellcaster" else str(b))))]})
		if with_limit:
			var n := 0
			for it: Variant in _arr(sheet.get("items")):
				if it is Dictionary and bool((it as Dictionary).get("attuned", false)) and str((it as Dictionary).get("uid", "")) != str(item.get("uid", "")):
					n += 1
			if n + 1 > Store.i(rs.core("attunement_max", 3), 3):
				out.append({"code": "attunement_over", "args": [n + 1, Store.i(rs.core("attunement_max", 3), 3)]})
	var plus_list: Array = _arr(data.get("plus"))
	if str(item.get("ref", "")).begins_with("magic_item:") and not plus_list.is_empty():
		var p := Store.i(item.get("plus", 0))
		if not plus_list.map(func(x: Variant) -> int: return Store.i(x)).has(p):
			out.append({"code": "plus_invalid", "args": [p]})
	return out


## attune_by: class slugs, "spellcaster" (any class that casts), or species slugs.
static func attune_by_ok(sheet: Dictionary, rs: RuleSet, by: Array) -> bool:
	var levels := CharCalc.class_levels({"sheet": sheet})
	for b: Variant in by:
		var s := str(b)
		if levels.has(s):
			return true
		if s == "spellcaster":
			for c: Variant in levels:
				if not rs.cast_of(str(c)).is_empty():
					return true
		if str((sheet.get("species", {}) as Dictionary).get("ref", "")) == s if sheet.get("species") is Dictionary else false:
			return true
	return false


static func _check_identity(out: Array[Dictionary], sheet: Dictionary, rs: RuleSet) -> void:
	var sp: Dictionary = sheet.get("species", {}) if sheet.get("species") is Dictionary else {}
	var ref := str(sp.get("ref", ""))
	if not ref.is_empty():
		var sd := rs.species(ref)
		if sd.is_empty():
			out.append(issue("warn", "unknown_ref", "species", [ref]))
		else:
			var lin := str(sp.get("lineage", ""))
			if not lin.is_empty() and rs.lineage(lin, ref).is_empty():
				out.append(issue("error", "choice_invalid", "species.lineage", [lin]))
			var size := str(sp.get("size", ""))
			var sizes: Variant = sd.get("size", [])
			if not size.is_empty() and sizes is Array and not (sizes as Array).is_empty() and not (size in sizes):
				out.append(issue("error", "choice_invalid", "species.size", [size]))
	var bg := str((sheet.get("background", {}) as Dictionary).get("ref", "")) if sheet.get("background") is Dictionary else ""
	if not bg.is_empty() and rs.background(bg).is_empty():
		out.append(issue("warn", "unknown_ref", "background", [bg]))


static func _deviation_issues(doc: Dictionary, derived: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for dv: Dictionary in deviations(doc, derived):
		if str(dv.get("kind", "override")) != "override":
			out.append(issue("deviation", "deviation", str(dv["key"]), [str(dv["key"]), "–", "✓" if str(dv["kind"]) == "prof_extra" else "✗"]))
			continue
		out.append(issue("deviation", "deviation", str(dv["key"]), [str(dv["key"]), str(dv["rule"]), str(dv["value"])],
			{"action": "set_override", "args": {"key": dv["key"], "value": null}}))
	return out

# ================================================================ deviations, ability methods

## Overrides and imported proficiency changes: [{key, rule, value, own, origin, mode, default, kind}].
## value = the effective value (offset: rule + own − recorded rule; pin: own).
static func deviations(doc: Dictionary, derived: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var sheet := CharCalc.sheet_of(doc)
	var ov: Dictionary = sheet.get("overrides", {}) if sheet.get("overrides") is Dictionary else {}
	var keys: Array = ov.keys()
	keys.sort()
	for k: Variant in keys:
		if not (ov[k] is Dictionary):
			continue
		var o: Dictionary = ov[k]
		var r: Variant = CharCalc.rule_value(derived, str(k))
		out.append({"key": str(k), "rule": r, "value": CharCalc.override_effective(o, r), "own": o.get("value"),
			"origin": str(o.get("origin", "manual")), "mode": str(o.get("mode", "pin")), "default": bool(o.get("default", false)), "kind": "override"})
	var extra: Dictionary = sheet.get("profs_extra", {}) if sheet.get("profs_extra") is Dictionary else {}
	for kind: Variant in extra:
		var v: Variant = extra[kind]
		var entries: Array = []
		if v is Array:
			entries = v
		elif v is Dictionary:
			for k2: Variant in v:
				entries.append(v[k2] if v[k2] is Dictionary else {"key": str(k2)})
		for e: Variant in entries:
			if e is Dictionary and str((e as Dictionary).get("origin", "")) == "import":
				out.append({"key": "%s.%s" % [str(kind).trim_suffix("s"), str((e as Dictionary).get("key", ""))], "rule": false, "value": true,
					"own": true, "origin": "import", "mode": "pin", "default": false, "kind": "prof_extra"})
	var removed: Dictionary = sheet.get("profs_removed", {}) if sheet.get("profs_removed") is Dictionary else {}
	for e: Variant in _arr(removed.get("saves")):
		var key := str((e as Dictionary).get("key", "")) if e is Dictionary else str(e)
		out.append({"key": "save." + key, "rule": true, "value": false, "own": false, "origin": "import", "mode": "pin", "default": false,
			"kind": "prof_removed"})
	return out


## Point buy: 8..15 (core.point_buy), cost table, budget 27. -> {ok, spent, budget, errors: [{code, ability, min, max}]}
static func point_buy(base: Dictionary, rs: RuleSet) -> Dictionary:
	var pbd: Dictionary = rs.core("point_buy", {}) if rs != null and rs.core("point_buy", {}) is Dictionary else {}
	var budget := Store.i(pbd.get("budget", 27), 27)
	var lo := Store.i(pbd.get("min", 8), 8)
	var hi := Store.i(pbd.get("max", 15), 15)
	var cost: Dictionary = pbd.get("cost", {"8": 0, "9": 1, "10": 2, "11": 3, "12": 4, "13": 5, "14": 7, "15": 9}) if pbd.get("cost") is Dictionary \
		else {"8": 0, "9": 1, "10": 2, "11": 3, "12": 4, "13": 5, "14": 7, "15": 9}
	var spent := 0
	var errors: Array = []
	for a: String in CharCalc.ABILITIES:
		var v := Store.i(base.get(a, lo), lo)
		if v < lo or v > hi:
			errors.append({"code": "point_buy_range", "ability": a, "min": lo, "max": hi})
			continue
		spent += Store.i(cost.get(str(v), 0))
	if spent > budget:
		errors.append({"code": "point_buy_over", "ability": "", "min": lo, "max": hi})
	return {"ok": errors.is_empty(), "spent": spent, "budget": budget, "errors": errors}


## Standard array: the base scores are an exact permutation of core.standard_array. -> {ok, array}
static func standard_array(base: Dictionary, rs: RuleSet) -> Dictionary:
	var arr: Array = []
	var sa: Variant = rs.core("standard_array", [15, 14, 13, 12, 10, 8]) if rs != null else [15, 14, 13, 12, 10, 8]
	for v: Variant in (sa if sa is Array else []):
		arr.append(Store.i(v))
	var have: Array = []
	for a: String in CharCalc.ABILITIES:
		have.append(Store.i(base.get(a, 0)))
	var s1 := arr.duplicate()
	var s2 := have.duplicate()
	s1.sort()
	s2.sort()
	return {"ok": s1 == s2, "array": arr.map(func(x: Variant) -> String: return str(x))}

# ================================================================ single questions (pickers, assistants)

## May this spell be added for class_slug? spell = rs.spell(slug) (rules package index). -> {ok, reason, text}
## reasons: not_a_caster | not_on_list | level_too_high | unknown
static func spell_allowed(doc: Dictionary, rs: RuleSet, derived: Dictionary, spell: Dictionary, class_slug: String) -> Dictionary:
	var slug := spell_slug(rs, spell)
	if slug.is_empty():
		return {"ok": false, "reason": "unknown", "text": I18n.t("Not in the rules package.")}
	var sc: Dictionary = {}
	for row: Dictionary in derived.get("spellcasting", []):
		if str(row["class"]) == class_slug:
			sc = row
	if sc.is_empty():
		return {"ok": false, "reason": "not_a_caster", "text": I18n.t("Not on your list")}
	var extra: Array = _arr((derived.get("spells_extra", {}) as Dictionary).get(class_slug)) if derived.get("spells_extra") is Dictionary else []
	if not (slug in rs.spell_list(class_slug)) and not (slug in extra):
		return {"ok": false, "reason": "not_on_list", "text": I18n.t("Not on your list")}
	var lv := Store.i(spell.get("level", 0))
	if lv == 0 and int(sc.get("cantrips_max", 0)) <= 0:
		return {"ok": false, "reason": "level_too_high", "text": I18n.t("Level too high")}
	if lv > int(sc.get("max_level", 0)):
		return {"ok": false, "reason": "level_too_high", "text": I18n.t("Level too high")}
	if doc.is_empty():
		pass
	return {"ok": true, "reason": "", "text": ""}


## The slug of a spell row ("slug"/"ref" key, else looked up in the index).
static func spell_slug(rs: RuleSet, spell: Dictionary) -> String:
	for k: String in ["slug", "ref"]:
		if not str(spell.get(k, "")).is_empty():
			return str(spell[k])
	var spells := rs.table("spells")
	for s: Variant in spells:
		if is_same(spells[s], spell) or spells[s] == spell:
			return str(s)
	return ""


## May the character take this feat at a character level? strict_repeat false: an already taken feat is not counted
## (used when validating the feats the character has). -> {ok, reason (unknown|prereq|repeat|asi_option), missing: [], text}
static func feat_allowed(doc: Dictionary, rs: RuleSet, derived: Dictionary, feat_slug: String, at_level: int, taken: bool = false) -> Dictionary:
	var fd := rs.feat(feat_slug)
	if fd.is_empty():
		return {"ok": false, "reason": "unknown", "missing": [], "text": I18n.t("Not in the rules package.")}
	var missing := PackedStringArray()
	var pre: Dictionary = fd.get("prereq", {}) if fd.get("prereq") is Dictionary else {}
	if Store.i(pre.get("level", 0)) > maxi(at_level, 1):
		missing.append(I18n.t("Level %d") % Store.i(pre["level"]))
	var scores := {}
	for a: String in CharCalc.ABILITIES:
		scores[a] = int(((derived.get("abilities", {}) as Dictionary).get(a, {}) as Dictionary).get("score", 10))
	if pre.get("all") is Dictionary:
		for a: Variant in pre["all"]:
			if int(scores.get(str(a), 10)) < Store.i(pre["all"][a]):
				missing.append("%s %d" % [ability_label(str(a)), Store.i(pre["all"][a])])
	if pre.get("any") is Dictionary and not (pre["any"] as Dictionary).is_empty():
		var ok_any := false
		var alts := PackedStringArray()
		for a: Variant in pre["any"]:
			alts.append("%s %d" % [ability_label(str(a)), Store.i(pre["any"][a])])
			if int(scores.get(str(a), 10)) >= Store.i(pre["any"][a]):
				ok_any = true
		if not ok_any:
			missing.append((" " + I18n.t("or") + " ").join(alts))
	var feature := str(pre.get("feature", ""))
	if not feature.is_empty():
		var has := false
		if feature == "spellcasting":
			has = not (derived.get("spellcasting", []) as Array).is_empty()
		else:
			for f: Dictionary in derived.get("features", []):
				if str(f["id"]) == feature or (feature == "fighting_style" and str(f["id"]).contains("fighting-style")):
					has = true
		if not has:
			missing.append(rs.name_of("feature", feature) if feature != "spellcasting" else I18n.t("Spellcasting"))
	var prof := str(pre.get("prof", ""))
	if not prof.is_empty() and not (prof in ((derived.get("profs", {}) as Dictionary).get("armor", []) as Array)):
		missing.append(rs.name_of("armor_cat", prof))
	if not missing.is_empty():
		return {"ok": false, "reason": "prereq", "missing": Array(missing), "text": ", ".join(missing)}
	if not taken and not bool(fd.get("repeatable", false)):
		for f: Dictionary in derived.get("feats", []):
			if str(f["ref"]) == feat_slug:
				return {"ok": false, "reason": "repeat", "missing": [], "text": I18n.t("Already taken")}
	if doc.is_empty():
		pass
	return {"ok": true, "reason": "", "missing": [], "text": ""}


## What option_allowed needs about a character, built once per derive (CharCalc._choices): its class levels, the features
## and chosen options it has, the spells on its sheet, the open cantrip slots per class and the chosen option records
## (RuleEffects.collect().options, in the order they were taken). d: the derive so far (features, spells, spellcasting).
static func option_context(doc: Dictionary, rs: RuleSet, d: Dictionary, options: Array, levels: Dictionary) -> Dictionary:
	var sheet := CharCalc.sheet_of(doc)
	var have := {}
	for f: Variant in _arr(d.get("features")):
		if f is Dictionary:
			have[str((f as Dictionary).get("id", ""))] = true
	for o: Variant in options:
		if o is Dictionary:
			have[str((o as Dictionary).get("ref", ""))] = true
	var spells := {}
	for s: Variant in _arr(sheet.get("spells")):
		if s is Dictionary and not str((s as Dictionary).get("ref", "")).is_empty():
			spells[str(s["ref"])] = true
	for s2: Variant in _arr(d.get("spells")):
		if s2 is Dictionary and not str((s2 as Dictionary).get("ref", "")).is_empty():
			spells[str(s2["ref"])] = true
	var open_cantrips := {}
	for sc: Variant in _arr(d.get("spellcasting")):
		if not (sc is Dictionary):
			continue
		var cls := str((sc as Dictionary).get("class", ""))
		var n := 0
		for s3: Variant in _arr(sheet.get("spells")):
			if s3 is Dictionary and str((s3 as Dictionary).get("class", "")) == cls and str((s3 as Dictionary).get("src", "class")) == "class" \
					and Store.i(rs.spell(str((s3 as Dictionary).get("ref", ""))).get("level", -1)) == 0:
				n += 1
		open_cantrips[cls] = int((sc as Dictionary).get("cantrips_max", 0)) - n
	return {"sheet": sheet, "rs": rs, "levels": levels, "have": have, "spells": spells, "open_cantrips": open_cantrips, "options": options}


## May an option (a feature offered by a choose kind "feature") be chosen in choice point cp? Prerequisites (prereq:
## level of its owner class, a feature or chosen option, a known spell, a known cantrip that deals damage / attacks – a
## cantrip still to be learned at this level counts) and repeats (a non-repeatable option taken in another choice point
## first). Values that are no option feature (Magic Initiate's class list) are always allowed.
## -> {ok, reason ("" | prereq | repeat), text (translated)}
static func option_allowed(ctx: Dictionary, opt: String, cp: Dictionary) -> Dictionary:
	var rs: RuleSet = ctx.get("rs") as RuleSet
	var fd := rs.feature(opt) if rs != null else {}
	if fd.is_empty():
		return {"ok": true, "reason": "", "text": ""}
	var owner := str(fd.get("owner", ""))
	var cls := owner.substr(6) if owner.begins_with("class:") else str(cp.get("class", ""))
	var levels: Dictionary = ctx.get("levels", {})
	var missing := PackedStringArray()
	var pre: Dictionary = fd.get("prereq", {}) if fd.get("prereq") is Dictionary else {}
	if pre.has("level") and int(levels.get(cls, 0)) < Store.i(pre["level"]):
		missing.append(I18n.t("%s level %d") % [rs.name_of("class", cls), Store.i(pre["level"])])
	var need_f := str(pre.get("feature", ""))
	if not need_f.is_empty() and not (ctx.get("have", {}) as Dictionary).has(need_f):
		missing.append(rs.name_of("feature", need_f))
	var need_s := str(pre.get("spell", ""))
	if not need_s.is_empty() and not (ctx.get("spells", {}) as Dictionary).has(need_s) and not _cantrip_pending(ctx, cls, need_s, ""):
		missing.append(rs.name_of("spell", need_s))
	var need_c := str(pre.get("cantrip", ""))
	if not need_c.is_empty():
		var known := RuleEffects.known_spells(ctx.get("sheet", {}), rs, cls, need_c).filter(func(x: Variant) -> bool:
			return Store.i(rs.spell(str(x)).get("level", -1)) == 0)
		if known.is_empty() and not _cantrip_pending(ctx, cls, "", need_c):
			missing.append(I18n.t("a %s cantrip that deals damage") % rs.name_of("class", cls) if need_c == "damage"
				else I18n.t("a %s cantrip with an attack roll") % rs.name_of("class", cls))
	if not missing.is_empty():
		return {"ok": false, "reason": "prereq", "text": ", ".join(missing)}
	if not bool(fd.get("repeatable", false)):
		# taken in another choice point first (the first record keeps it; later ones are repeats)
		for o: Variant in _arr(ctx.get("options")):
			if o is Dictionary and str((o as Dictionary).get("ref", "")) == opt:
				if str((o as Dictionary).get("choice", "")) != str(cp.get("id", "")):
					return {"ok": false, "reason": "repeat", "text": I18n.t("Already taken")}
				break
	return {"ok": true, "reason": "", "text": ""}


## A cantrip slot of the class is still open and the class list has a matching cantrip (the spell `ref`, or one matching
## the known filter): a prerequisite that the character can still meet at this level.
static func _cantrip_pending(ctx: Dictionary, cls: String, ref: String, filter: String) -> bool:
	if int((ctx.get("open_cantrips", {}) as Dictionary).get(cls, 0)) <= 0:
		return false
	var rs: RuleSet = ctx.get("rs") as RuleSet
	for s: String in rs.spell_list(cls):
		var sd := rs.spell(s)
		if Store.i(sd.get("level", -1)) != 0:
			continue
		if (not ref.is_empty() and s == ref) or (ref.is_empty() and RuleEffects.spell_matches(sd, filter)):
			return true
	return false


## Attunement limit, attune_by, +N of variant items. -> {ok, reason (issue code), text}
static func item_allowed(doc: Dictionary, rs: RuleSet, item: Dictionary) -> Dictionary:
	var sheet := CharCalc.sheet_of(doc)
	var r := _item_checks(sheet, rs, item, true)
	if r.is_empty():
		return {"ok": true, "reason": "", "text": ""}
	var first: Dictionary = r[0]
	var nm := str(item.get("name", "")) if not str(item.get("name", "")).is_empty() else rs.name_of("item", str(item.get("ref", "")))
	var args: Array = [nm] + (first.get("args", []) as Array)
	if str(first["code"]) == "attunement_over":
		args = first.get("args", [])
	return {"ok": false, "reason": str(first["code"]), "text": text(issue("error", str(first["code"]), "", args))}

# ================================================================ actions

## What CharBuild asks first while the helper is on: the action's own checks plus every NEW error/warning the action would
## leave behind (issues the character already had before are not blamed on it). -> issues
static func check_action(doc: Dictionary, rs: RuleSet, action: String, a: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if rs == null:
		return out
	var before := CharCalc.derive(doc, rs, {"house": a.get("house", {})})
	out.append_array(_pre(doc, rs, before, action, a))
	if has_error(out):
		return out
	var res := CharBuild.apply_raw(doc, rs, action, a)
	if not bool(res.get("ok", false)):
		out.append(issue("error", str(res.get("code", "choice_invalid")), action, res.get("args", [action])))
		return out
	var after := CharCalc.derive(res["doc"], rs, {"house": a.get("house", {})})
	var had := {}
	for i: Dictionary in before["issues"]:
		had["%s|%s" % [i["code"], i["key"]]] = true
	for i: Dictionary in after["issues"]:
		if not (str(i["sev"]) in ["error", "warn"]) or str(i["code"]) == "choice_missing":
			continue
		if not had.has("%s|%s" % [i["code"], i["key"]]):
			out.append(i)
	return out


## Checks that belong to the action itself (not visible in the resulting state).
static func _pre(doc: Dictionary, rs: RuleSet, derived: Dictionary, action: String, a: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var sheet := CharCalc.sheet_of(doc)
	match action:
		"add_level":
			var cls := str(a.get("class", ""))
			if rs.klass(cls).is_empty():
				out.append(issue("error", "unknown_ref", "levels", [cls]))
				return out
			if _arr(sheet.get("levels")).size() >= 20:
				out.append(issue("error", "choice_invalid", "levels", [I18n.t("level 20 is the highest level")]))
				return out
			var mc := Multiclass.can_add(doc, rs, cls)
			if not bool(mc["ok"]):
				out.append(issue("error", "mc_prereq", "levels", [rs.name_of("class", cls), mc_text(mc)]))
			if not _arr(sheet.get("levels")).is_empty():
				var die := Store.i(rs.klass(cls).get("hd", 8), 8)
				var how := str(a.get("hp_how", "avg"))
				if how == "manual":
					out.append(issue("error", "choice_invalid", "levels.hp", [I18n.t("typed hit points")]))
				else:
					var hp := rs.adapter.hp_level(die, how, Store.i(a.get("hp_roll", 0)), _house(a))
					if not bool(hp["ok"]):
						out.append(issue("error", str(hp["error"]), "levels.hp", [die]))
		"set_abilities":
			if str(a.get("method", "manual")) == "manual" and not _dict(a.get("base")).is_empty():
				out.append(issue("error", "choice_invalid", "abilities_base", [I18n.t("manual ability scores")]))
		"remove_spell", "set_spell_state":
			var sw := swap_check(doc, rs, derived, str(a.get("ref", "")), str(a.get("class", "")), str(a.get("state", "")) if action == "set_spell_state" else "")
			if not bool(sw["ok"]):
				out.append(sw["issue"])
		"update_item", "add_item":
			pass
		"apply_starting_equipment":
			var eq := CharBuild.starting_items(doc, rs, a)
			if not bool(eq["ok"]):
				out.append(issue("error", "choice_invalid", "equip", [str(eq["error"])]))
	return out


static func _house(a: Dictionary) -> Dictionary:
	return a["house"] if a.get("house") is Dictionary else {}


## "Strength 13 or Dexterity 13" texts of a Multiclass.can_add result.
static func mc_text(mc: Dictionary) -> String:
	var parts := PackedStringArray()
	var any_parts := PackedStringArray()
	for m: Variant in mc.get("missing", []):
		var t := "%s %d" % [ability_label(str((m as Dictionary)["ability"])), int((m as Dictionary)["need"])]
		if bool((m as Dictionary).get("any", false)):
			any_parts.append(t)
		else:
			parts.append(t)
	if not any_parts.is_empty():
		parts.append((" " + I18n.t("or") + " ").join(any_parts))
	return ", ".join(parts)


## Is removing / unpreparing a spell a replacement, and is one left? new_state "" = removal.
## -> {ok, what: "spells"|"cantrips"|"", consume: bool, issue}
static func swap_check(doc: Dictionary, rs: RuleSet, derived: Dictionary, ref: String, cls: String, new_state: String) -> Dictionary:
	var sheet := CharCalc.sheet_of(doc)
	var entry: Dictionary = {}
	for s: Variant in _arr(sheet.get("spells")):
		if s is Dictionary and str((s as Dictionary).get("ref", "")) == ref and str((s as Dictionary).get("class", "")) == cls:
			entry = s
	var ok := {"ok": true, "what": "", "consume": false, "issue": {}}
	if entry.is_empty() or str(entry.get("src", "class")) != "class" or str(entry.get("state", "")) == "always":
		return ok
	var sc: Dictionary = {}
	for row: Dictionary in derived.get("spellcasting", []):
		if str(row["class"]) == cls:
			sc = row
	if sc.is_empty():
		return ok
	var lv := Store.i(rs.spell(ref).get("level", 0))
	var what := "cantrips" if lv == 0 else "spells"
	var state := str(entry.get("state", "prepared"))
	var counted := ""
	var limit := -1
	if lv == 0:
		counted = state
		limit = int(sc["cantrips_max"])
	elif int(sc["known_max"]) >= 0:
		counted = "known"
		limit = int(sc["known_max"])
	else:
		counted = "prepared"
		limit = int(sc["prepared_max"])
	if lv > 0 and state != counted:
		return ok
	if lv > 0 and new_state == counted:
		return ok
	if lv == 0 and not new_state.is_empty():
		return ok
	var count := 0
	for s: Variant in _arr(sheet.get("spells")):
		if not (s is Dictionary) or str((s as Dictionary).get("class", "")) != cls or str((s as Dictionary).get("src", "class")) != "class":
			continue
		var sl := Store.i(rs.spell(str((s as Dictionary).get("ref", ""))).get("level", 0))
		if (lv == 0 and sl == 0) or (lv > 0 and sl > 0 and str((s as Dictionary).get("state", "")) == counted):
			count += 1
	if limit < 0 or count < limit:
		return ok
	var mode := rs.swap_mode(cls, what)
	match mode:
		"long_rest_any":
			return ok
		"level_up_one", "long_rest_one":
			var left := Store.i(_dict(_dict(sheet.get("swaps")).get(cls)).get(what, 0))
			if left > 0:
				return {"ok": true, "what": what, "consume": true, "issue": {}}
	return {"ok": false, "what": what, "consume": false,
		"issue": issue("error", "swap_not_allowed", "spells.%s.%s" % [cls, ref], [rs.name_of("spell", ref), I18n.t(str(SWAP_TEXT.get(mode, "never")))])}


static func _arr(v: Variant) -> Array:
	return v if v is Array else []


static func _dict(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}
