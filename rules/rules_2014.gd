class_name Rules2014
extends RulesAdapter
## 5E 2014 (SRD 5.1) edition rules that live in code (design 2.3).


## Fixed species + subrace bonuses (species.asi / lineages.<l>.asi, e.g. dwarf CON +2, hill dwarf WIS +1).
## Chosen bonuses (half-elf +1/+1) are `asi` effects with choose and come through the effect interpreter.
func ability_bonuses(doc: Dictionary, rs: RuleSet) -> Array:
	var out: Array = []
	var sp: Variant = _sheet(doc).get("species", {})
	if not (sp is Dictionary) or rs == null:
		return out
	var ref := str((sp as Dictionary).get("ref", ""))
	var lin := str((sp as Dictionary).get("lineage", ""))
	_add_asi(out, rs.species(ref).get("asi", {}), "species:" + ref)
	if not lin.is_empty():
		_add_asi(out, rs.lineage(lin, ref).get("asi", {}), "lineage:" + lin)
	return out


static func _add_asi(out: Array, asi: Variant, src: String) -> void:
	if not (asi is Dictionary):
		return
	for a: Variant in asi:
		var v := Store.i(asi[a])
		if v != 0 and str(a) in RulesSchema.ABILITIES:
			out.append({"ability": str(a), "value": v, "src": src})


## Preparing casters (cleric, druid, wizard: mod + level; paladin: mod + half level) prepare at least 1 – but only once the
## class has spell slots (a level-1 paladin prepares nothing). Known casters return -1.
func prepared_max(rs: RuleSet, class_slug: String, class_level: int, mod: int) -> int:
	var cast := rs.cast_of(class_slug)
	if cast.is_empty() or not bool(cast.get("prepares", false)):
		return -1
	if rs.class_slots(class_slug, class_level).is_empty():
		return 0
	var lv := class_level / 2 if str(cast.get("type", "full")) == "half" else class_level
	return maxi(1, mod + lv)


## Known casters (bard, ranger, sorcerer, warlock): the class table column "k".
func known_max(rs: RuleSet, class_slug: String, class_level: int) -> int:
	var cast := rs.cast_of(class_slug)
	if cast.is_empty() or bool(cast.get("prepares", false)):
		return -1
	return Store.i(rs.class_row(class_slug, class_level).get("k", 0))


func half_caster_round_up() -> bool:
	return false


func long_rest_hit_dice(max_total: int) -> int:
	return maxi(1, max_total / 2)


## The six-step table: 1 disadvantage on ability checks, 2 speed halved, 3 disadvantage on attacks and saves,
## 4 hit point maximum halved, 5 speed 0, 6 death.
func exhaustion(level: int) -> Dictionary:
	var l := clampi(level, 0, 6)
	return {"level": l, "d20": 0, "speed": 0, "check_dis": l >= 1, "speed_half": l >= 2, "attack_save_dis": l >= 3,
		"hp_half": l >= 4, "speed_zero": l >= 5, "dead": l >= 6}


## Species languages (species.languages: [fixed] or {fixed, choose, from}) + background language choices
## (backgrounds.<b>.languages: [fixed] or {choose, from}).
func starting_languages(doc: Dictionary, rs: RuleSet) -> Dictionary:
	var fixed: Array = []
	var sources: Array = []
	var total := 0
	var sp: Variant = _sheet(doc).get("species", {})
	var sp_ref := str((sp as Dictionary).get("ref", "")) if sp is Dictionary else ""
	var lin := str((sp as Dictionary).get("lineage", "")) if sp is Dictionary else ""
	for pair: Array in [[rs.species(sp_ref).get("languages"), "species:%s:languages" % sp_ref],
			[rs.lineage(lin, sp_ref).get("languages") if not lin.is_empty() else null, "species:%s:%s:languages" % [sp_ref, lin]]]:
		total += _lang_source(pair[0], str(pair[1]), fixed, sources)
	var bg: Variant = _sheet(doc).get("background", {})
	var bg_ref := str((bg as Dictionary).get("ref", "")) if bg is Dictionary else ""
	total += _lang_source(rs.background(bg_ref).get("languages"), "background:%s:languages" % bg_ref, fixed, sources)
	return {"fixed": fixed, "choose": total, "from": "languages", "sources": sources}


static func _lang_source(v: Variant, id: String, fixed: Array, sources: Array) -> int:
	if v is Array:
		for l: Variant in v:
			if not (str(l) in fixed):
				fixed.append(str(l))
		return 0
	if v is Dictionary:
		var d: Dictionary = v
		for l: Variant in (d.get("fixed", []) if d.get("fixed") is Array else []):
			if not (str(l) in fixed):
				fixed.append(str(l))
		var n := Store.i(d.get("choose", 0))
		if n > 0:
			sources.append({"id": id, "n": n, "from": d.get("from", "languages")})
		return n
	return 0
