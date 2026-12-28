class_name CharCalc
extends RefCounted
## Derives every computed value of a character (design 2.4 `Derived`) from doc.sheet and a rule set. Pure and static.
##
## The derive is the RULE side only: overrides (1.4) are NOT applied here – SheetDoc.effective adds derived.eff on top.
## Exceptions: a free derive (rs == null) reads the `level` and `pb` overrides, because nothing else can give them, and
## ability overrides change the modifiers every dependent value uses (abilities.<a>.score stays the rule score).
## Values the derive cannot compute are null (free derive: ac, hp_max, speed …) so callers fall back to sheet.proj (3.6).
## ctx: {house: {hp_max: bool}, names: Callable(kind, slug) -> String (display names from callers; "" = use the data)}.

const ABILITIES: Array[String] = ["str", "dex", "con", "int", "wis", "cha"]
## Skill → ability of the free derive (no rule set): the SRD table.
const SKILLS := {"acrobatics": "dex", "animal-handling": "wis", "arcana": "int", "athletics": "str", "deception": "cha",
	"history": "int", "insight": "wis", "intimidation": "cha", "investigation": "int", "medicine": "wis", "nature": "int",
	"perception": "wis", "performance": "cha", "persuasion": "cha", "religion": "int", "sleight-of-hand": "dex", "stealth": "dex",
	"survival": "wis"}
const ARMOR_CATS := ["light", "medium", "heavy"]


static func ability_mod(score: int) -> int:
	return floori((score - 10) / 2.0)


static func hp_avg(die: int) -> int:
	return die / 2 + 1


## Class levels {"fighter": 3, "wizard": 2} from sheet.levels (in order of first appearance), plus classes_free names.
static func class_levels(doc: Dictionary) -> Dictionary:
	var sheet := sheet_of(doc)
	var out := {}
	for row: Variant in _arr(sheet.get("levels")):
		if row is Dictionary and not str((row as Dictionary).get("class", "")).is_empty():
			var c := str(row["class"])
			out[c] = int(out.get(c, 0)) + 1
	for f: Variant in _arr(sheet.get("classes_free")):
		if f is Dictionary and not str((f as Dictionary).get("name", "")).is_empty():
			out[str(f["name"])] = int(out.get(str(f["name"]), 0)) + Store.i((f as Dictionary).get("level", 1), 1)
	return out


static func sheet_of(doc: Dictionary) -> Dictionary:
	return doc["sheet"] if doc.get("sheet") is Dictionary else {}


## Final ability scores only (base → bonuses → ASIs/feats → set_score): {str: n, …}.
static func scores(doc: Dictionary, rs: RuleSet) -> Dictionary:
	var col := RuleEffects.collect(doc, rs) if rs != null else {"effects": []}
	var ab := _abilities(doc, rs, col["effects"])
	var out := {}
	for a: String in ABILITIES:
		out[a] = int((ab[a] as Dictionary)["score"])
	return out


## The derive. rs null → free derive (only base maths).
static func derive(doc: Dictionary, rs: RuleSet, ctx: Dictionary = {}) -> Dictionary:
	if rs == null:
		return _free(doc, ctx)
	var sheet := sheet_of(doc)
	var col := RuleEffects.collect(doc, rs)
	var effects: Array = col["effects"]
	var co := RuleEffects.class_order(sheet)
	var levels_map := {}
	for pair: Array in co["order"]:
		levels_map[str(pair[0])] = int(pair[1])
	var free_levels := 0
	for f: Variant in _arr(sheet.get("classes_free")):
		if f is Dictionary:
			free_levels += Store.i((f as Dictionary).get("level", 1), 1)
	var level := int(co["total"]) + free_levels
	var lv1 := maxi(1, level)
	var pb := rs.pb(lv1)
	var subclasses: Dictionary = sheet.get("subclasses", {}) if sheet.get("subclasses") is Dictionary else {}
	var names := _namer(rs, ctx)
	var d := {"rules": rs.id, "rules_version": rs.version, "helper": bool(sheet.get("helper", false)), "free": false,
		"rules_state": "ok", "level": level, "pb": pb, "xp_next": rs.xp_for(lv1 + 1) if lv1 < 20 else -1}
	# ---------------------------------------------------------------- abilities
	var abl := _abilities(doc, rs, effects)
	d["abilities"] = abl
	var mods := {}
	var ns := {"pb": pb, "level": level, "plus": 0, "_rs": rs, "_levels": levels_map,
		"caster_level": Multiclass.caster_level(levels_map, rs, subclasses)}
	for a: String in ABILITIES:
		mods[a] = int((abl[a] as Dictionary)["mod"])
		ns["mod." + a] = mods[a]
		ns["score." + a] = int((abl[a] as Dictionary)["value"])
	# ---------------------------------------------------------------- worn gear (gates)
	var worn := _worn(sheet, rs)
	var st := {"armor": not (worn["armor"] as Dictionary).is_empty(), "shield": not (worn["shield"] as Dictionary).is_empty(),
		"heavy": str((worn["armor_data"] as Dictionary).get("cat", "")) == "heavy", "this_worn": true}
	# ---------------------------------------------------------------- sort the effects
	var acc := _sort_effects(effects, ns, st)
	var bonus: Dictionary = acc["bonus"]
	# ---------------------------------------------------------------- proficiencies
	var pr := _profs(sheet, rs, effects)
	var half := _half_prof(acc["half"], pb)
	# saves
	var saves := {}
	var save_list: Array = []
	for a: String in ABILITIES:
		var p := 1 if (pr["saves"] as Dictionary).has(a) else 0
		var parts: Array = [{"src": "mod", "v": mods[a]}]
		if p > 0:
			parts.append({"src": "pb", "v": pb})
			save_list.append(a)
		parts.append_array(_parts(bonus, "save.all"))
		parts.append_array(_parts(bonus, "save." + a))
		saves[a] = {"bonus": _sum(parts), "prof": p, "parts": parts}
	d["saves"] = saves
	d["save_proficiencies"] = save_list
	# checks and skills
	var checks := {}
	for a: String in ABILITIES:
		var parts: Array = [{"src": "mod", "v": mods[a]}]
		if int(half["check"][a]) > 0:
			parts.append({"src": "half_prof", "v": half["check"][a]})
		parts.append_array(_parts(bonus, "check.all"))
		parts.append_array(_parts(bonus, "check." + a))
		checks[a] = _sum(parts)
	d["checks"] = checks
	var skills := {}
	for s: String in rs.skills():
		var ab := rs.skill_ability(s)
		var p: float = float((pr["skills"] as Dictionary).get(s, 0))
		var hv := int((half["skill"] as Dictionary).get(ab, 0))
		if p == 0.0 and hv > 0:
			p = 0.5
		var parts: Array = [{"src": "mod", "v": int(mods.get(ab, 0))}]
		if p >= 1.0:
			parts.append({"src": "pb", "v": floori(p * pb)})
		elif p > 0.0:
			parts.append({"src": "half_prof", "v": hv})
		parts.append_array(_parts(bonus, "check.all"))
		parts.append_array(_parts(bonus, "check." + ab))
		parts.append_array(_parts(bonus, "skill." + s))
		skills[s] = {"ability": ab, "bonus": _sum(parts), "prof": p, "parts": parts}
	d["skills"] = skills
	# initiative (a Dexterity check)
	var ip: Array = [{"src": "mod", "v": mods["dex"]}]
	if int(half["check"]["dex"]) > 0:
		ip.append({"src": "half_prof", "v": half["check"]["dex"]})
	ip.append_array(_parts(bonus, "check.all"))
	ip.append_array(_parts(bonus, "check.dex"))
	ip.append_array(_parts(bonus, "init"))
	d["init"] = {"bonus": _sum(ip), "parts": ip}
	var passive := {}
	for s: String in ["perception", "insight", "investigation"]:
		var b := int((skills.get(s, {"bonus": 0}) as Dictionary)["bonus"]) if skills.has(s) else int(mods[SKILLS[s]])
		passive[s] = 10 + b + _sum(_parts(bonus, "passive." + s))
	d["passive"] = passive
	d["situational"] = acc["situational"]
	# ---------------------------------------------------------------- AC
	d["ac"] = _ac(worn, mods, acc, rs, pr)
	# ---------------------------------------------------------------- speed, senses, size
	d["speed"] = _speed(sheet, rs, acc, worn, int(abl["str"]["value"]))
	var sp_ref := str(_dict(sheet.get("species")).get("ref", ""))
	var lin := str(_dict(sheet.get("species")).get("lineage", ""))
	var sd := rs.species(sp_ref)
	var ld := rs.lineage(lin, sp_ref) if not lin.is_empty() else {}
	var dv := maxi(Store.i(sd.get("darkvision", 0)), Store.i(ld.get("darkvision", 0)))
	dv = maxi(dv, int((acc["set_min"] as Dictionary).get("darkvision_ft", 0)))
	dv += _sum(_parts(bonus, "darkvision_ft"))
	d["darkvision_ft"] = dv
	d["senses"] = {"blindsight": 0, "tremorsense": 0, "truesight": 0}
	var size := str(_dict(sheet.get("species")).get("size", ""))
	if size.is_empty():
		var sizes: Variant = sd.get("size", [])
		if sizes is Array and (sizes as Array).size() >= 1:
			size = str(sizes[0]) if (sizes as Array).size() == 1 else ""
		elif sizes is String:
			size = sizes
	d["size"] = size if not size.is_empty() else ("medium" if not sd.is_empty() else "")
	# ---------------------------------------------------------------- classes, texts
	var classes: Array = []
	var ctexts := PackedStringArray()
	for pair: Array in co["order"]:
		var c := str(pair[0])
		var sub := str(subclasses.get(c, ""))
		classes.append({"slug": c, "name": names.call("class", c), "level": int(pair[1]), "hd": Store.i(rs.klass(c).get("hd", 8), 8),
			"subclass": sub, "subclass_name": names.call("subclass", sub) if not sub.is_empty() else ""})
	for f: Variant in _arr(sheet.get("classes_free")):
		if f is Dictionary:
			classes.append({"slug": "", "name": str((f as Dictionary).get("name", "")), "level": Store.i((f as Dictionary).get("level", 1), 1),
				"hd": 0, "subclass": "", "subclass_name": "", "free": true})
	for c: Dictionary in classes:
		ctexts.append(("%s %d" % [c["name"], c["level"]]) if classes.size() > 1 else str(c["name"]))
	d["classes"] = classes
	d["class_text"] = _text_or_null(" / ".join(ctexts) if not classes.is_empty() else "")
	var sub_text := ""
	for c: Dictionary in classes:
		if not str(c["subclass_name"]).is_empty():
			sub_text = str(c["subclass_name"])
			break
	d["subclass_text"] = sub_text
	var sp_name := str(_dict(sheet.get("species")).get("name", ""))
	d["species_text"] = (names.call("lineage", lin) if not ld.is_empty() and rs.edition == "2014" else names.call("species", sp_ref)) if not sd.is_empty() else sp_name
	var bg_ref := str(_dict(sheet.get("background")).get("ref", ""))
	d["background_text"] = names.call("background", bg_ref) if not rs.background(bg_ref).is_empty() else str(_dict(sheet.get("background")).get("name", ""))
	# ---------------------------------------------------------------- HP and hit dice
	var ex := rs.adapter.exhaustion(PeopleUtil.exhaustion_level(doc.get("conditions", [])))
	d["exhaustion"] = ex
	d["hp_max"] = _hp(sheet, rs, mods["con"], level, bonus, ex)
	var hd := {}
	var spent: Dictionary = sheet.get("hit_dice_spent", {}) if sheet.get("hit_dice_spent") is Dictionary else {}
	for c: Dictionary in classes:
		if int(c["hd"]) <= 0:
			continue
		var key := "d%d" % int(c["hd"])
		if not hd.has(key):
			hd[key] = {"max": 0, "spent": Store.i(spent.get(key, 0))}
		hd[key]["max"] = int(hd[key]["max"]) + int(c["level"])
	d["hit_dice"] = hd
	# ---------------------------------------------------------------- spellcasting
	_spellcasting(d, doc, rs, levels_map, subclasses, mods, pb, bonus, names, acc, int(co["total"]))
	# ---------------------------------------------------------------- attacks
	d["attacks"] = _attacks(sheet, rs, mods, pb, pr, acc, ns, d, names)
	# ---------------------------------------------------------------- features, traits, feats, resources
	var cids := {}
	for cp: Dictionary in col["choices"]:
		cids[str(cp["id"])] = true
	acc["choice_ids"] = cids
	_features(d, sheet, rs, levels_map, subclasses, acc, names, ns)
	d["options"] = _options(col["options"], sheet, rs, names, cids)
	d["feats"] = (col["feats"] as Array).map(func(f: Dictionary) -> Dictionary:
		return {"ref": f["ref"], "name": names.call("feat", str(f["ref"])), "src": f["src"], "level": f["level"], "ok": bool(f["known"])})
	d["profs"] = {"armor": (pr["armor"] as Dictionary).keys(), "weapons": (pr["weapons"] as Dictionary).keys(),
		"weapon_items": (pr["weapon_items"] as Dictionary).keys(), "tools": (pr["tools"] as Dictionary).keys(),
		"languages": (pr["languages"] as Dictionary).keys(), "languages_free": pr["languages_free"],
		"masteries": (acc["masteries"] as Dictionary).keys()}
	var lnames := PackedStringArray()
	for l: Variant in (pr["languages"] as Dictionary).keys():
		lnames.append(names.call("language", str(l)))
	for l: Variant in pr["languages_free"]:
		lnames.append(str(l))
	d["profs"]["languages_text"] = ", ".join(lnames)
	d["resist"] = (acc["resist"] as Dictionary).keys()
	d["immune"] = (acc["immune"] as Dictionary).keys()
	d["cond_immune"] = (acc["cond_immune"] as Dictionary).keys()
	d["rest_grants"] = acc["rest_grants"]
	d["notes"] = acc["notes"]
	# ---------------------------------------------------------------- items, attunement, carry, swaps
	var items_out: Array = []
	var attuned := 0
	var weight := Store.f(ctx.get("extra_weight"))
	for it: Variant in _arr(sheet.get("items")):
		if not (it is Dictionary):
			continue
		var item: Dictionary = it
		var stt := RuleEffects.item_state(item, rs)
		items_out.append({"uid": str(item.get("uid", "")), "active": stt["active"], "why": stt["why"], "effects_from": stt["effects_from"],
			"needs_attune": stt["needs_attune"]})
		if bool(item.get("attuned", false)):
			attuned += 1
		var w := Store.f(item.get("weight", 0.0))
		if w <= 0.0:
			w = Store.f(RuleEffects.item_data(item, rs).get("weight", 0.0))
		weight += w * maxi(0, Store.i(item.get("qty", 1), 1))
	d["items"] = items_out
	d["attunement"] = {"used": attuned, "max": Store.i(rs.core("attunement_max", 3), 3)}
	var cm := Store.f(rs.core("carry_mult", 15), 15.0)
	d["carry"] = {"capacity": int(abl["str"]["value"]) * cm * (1 + _sum(_parts(bonus, "carry_mult"))), "weight": snappedf(weight, 0.01)}
	d["swaps"] = _swaps(sheet, rs, levels_map)
	# ---------------------------------------------------------------- choices, issues
	var chs := _choices(doc, rs, col, ns, levels_map, names, pr, d)
	d["choices_open"] = chs["open"]
	d["choices"] = chs["all"]
	d["issues"] = CharValidate.check(doc, rs, d)
	return d


## Free derive: no rule set. Abilities, checks, saves and skills from the sheet's own data, pb from the pb override or the
## level (override → flat level → free classes), everything else null (comes from overrides / sheet.proj).
static func _free(doc: Dictionary, _ctx: Dictionary) -> Dictionary:
	var sheet := sheet_of(doc)
	var ov: Dictionary = sheet.get("overrides", {}) if sheet.get("overrides") is Dictionary else {}
	var free_levels := 0
	var classes: Array = []
	var texts := PackedStringArray()
	for f: Variant in _arr(sheet.get("classes_free")):
		if f is Dictionary:
			var lv := Store.i((f as Dictionary).get("level", 1), 1)
			free_levels += lv
			classes.append({"slug": "", "name": str((f as Dictionary).get("name", "")), "level": lv, "hd": 0, "subclass": "", "subclass_name": "", "free": true})
	for c: Dictionary in classes:
		texts.append(("%s %d" % [c["name"], c["level"]]) if classes.size() > 1 else str(c["name"]))
	var level := Store.i(doc.get("level", 1), 1)
	if free_levels > 0:
		level = free_levels
	if ov.get("level") is Dictionary:
		level = Store.i((ov["level"] as Dictionary).get("value", level), level)
	var pb := 2 + (clampi(level, 1, 20) - 1) / 4
	if ov.get("pb") is Dictionary:
		pb = Store.i((ov["pb"] as Dictionary).get("value", pb), pb)
	var rules_id := str(sheet.get("rules", ""))
	var d := {"rules": rules_id, "rules_version": "", "helper": bool(sheet.get("helper", false)), "free": true,
		"rules_state": "none" if rules_id.is_empty() else "missing", "level": level, "pb": pb, "xp_next": -1}
	var abl := _abilities(doc, null, [])
	d["abilities"] = abl
	var mods := {}
	for a: String in ABILITIES:
		mods[a] = int((abl[a] as Dictionary)["mod"])
	var pr := _profs(sheet, null, [])
	var saves := {}
	var save_list: Array = []
	for a: String in ABILITIES:
		var p := 1 if (pr["saves"] as Dictionary).has(a) else 0
		if p > 0:
			save_list.append(a)
		saves[a] = {"bonus": int(mods[a]) + p * pb, "prof": p, "parts": [{"src": "mod", "v": mods[a]}, {"src": "pb", "v": p * pb}]}
	d["saves"] = saves
	d["save_proficiencies"] = save_list
	d["checks"] = mods.duplicate()
	var skills := {}
	for s: String in SKILLS:
		var p: float = float((pr["skills"] as Dictionary).get(s, 0))
		skills[s] = {"ability": SKILLS[s], "bonus": int(mods[SKILLS[s]]) + floori(p * pb), "prof": p, "parts": [{"src": "mod", "v": mods[SKILLS[s]]}]}
	d["skills"] = skills
	d["init"] = {"bonus": mods["dex"], "parts": [{"src": "mod", "v": mods["dex"]}]}
	d["passive"] = {"perception": 10 + int(skills["perception"]["bonus"]), "insight": 10 + int(skills["insight"]["bonus"]),
		"investigation": 10 + int(skills["investigation"]["bonus"])}
	d["situational"] = {}
	d["ac"] = {"value": null, "formula": "", "parts": [], "candidates": []}
	d["speed"] = {"walk": null, "climb": 0, "swim": 0, "fly": 0, "burrow": 0, "parts": []}
	d["darkvision_ft"] = null
	d["senses"] = {"blindsight": 0, "tremorsense": 0, "truesight": 0}
	d["size"] = str(_dict(sheet.get("species")).get("size", ""))
	d["classes"] = classes
	d["class_text"] = _text_or_null(" / ".join(texts) if not classes.is_empty() else "")
	d["subclass_text"] = null
	d["species_text"] = _text_or_null(str(_dict(sheet.get("species")).get("name", "")))
	d["background_text"] = _text_or_null(str(_dict(sheet.get("background")).get("name", "")))
	d["exhaustion"] = {"level": PeopleUtil.exhaustion_level(doc.get("conditions", [])), "d20": 0, "speed": 0}
	d["hp_max"] = {"value": null, "parts": []}
	d["hit_dice"] = {}
	d["spellcasting"] = []
	d["spell_dc"] = null
	d["spell_attack"] = null
	d["slots"] = []
	d["pact"] = {"level": 0, "max": 0, "used": Store.i(sheet.get("pact_used", 0))}
	var spells: Array = []
	for s: Variant in _arr(sheet.get("spells")):
		if s is Dictionary:
			var sd: Dictionary = s
			spells.append({"ref": str(sd.get("ref", "")), "name": str(sd.get("name", "")), "level": Store.i(sd.get("level", 0)),
				"class": str(sd.get("class", "")), "state": str(sd.get("state", "known")), "always": str(sd.get("state", "")) == "always",
				"src": str(sd.get("src", "manual")), "ok": true, "issue": ""})
	d["spells"] = spells
	var attacks: Array = []
	for a: Variant in _arr(sheet.get("attacks_extra")):
		if a is Dictionary:
			attacks.append(_extra_attack(a))
	d["attacks"] = attacks
	d["features"] = []
	d["traits"] = []
	d["feats"] = []
	d["resources"] = []
	d["profs"] = {"armor": pr["armor"].keys(), "weapons": pr["weapons"].keys(), "weapon_items": pr["weapon_items"].keys(),
		"tools": pr["tools"].keys(), "languages": pr["languages"].keys(), "languages_free": pr["languages_free"], "masteries": [],
		"languages_text": ", ".join(PackedStringArray((pr["languages"] as Dictionary).keys() + (pr["languages_free"] as Array)))}
	d["resist"] = []
	d["immune"] = []
	d["cond_immune"] = []
	d["rest_grants"] = []
	d["notes"] = []
	var items_out: Array = []
	var attuned := 0
	var weight := Store.f(_ctx.get("extra_weight"))
	for it: Variant in _arr(sheet.get("items")):
		if it is Dictionary:
			var item: Dictionary = it
			var active := bool(item.get("equipped", false))
			items_out.append({"uid": str(item.get("uid", "")), "active": active, "why": "" if active else "not_equipped",
				"effects_from": "own" if not _arr(item.get("effects")).is_empty() else "none", "needs_attune": false})
			attuned += int(bool(item.get("attuned", false)))
			weight += Store.f(item.get("weight", 0.0)) * maxi(0, Store.i(item.get("qty", 1), 1))
	d["items"] = items_out
	d["attunement"] = {"used": attuned, "max": 3}
	d["carry"] = {"capacity": int(abl["str"]["value"]) * 15, "weight": snappedf(weight, 0.01)}
	d["swaps"] = {}
	d["choices_open"] = []
	d["choices"] = []
	d["issues"] = CharValidate.check(doc, null, d)
	return d


# ================================================================ parts

## Abilities: base → species/background bonuses (not for abilities_final) → ASIs and feat increases (capped at
## ability_max or the effect's cap) → set_score (max(score, value), ignores the cap).
## -> {a: {score, mod, parts, base, over (score above its cap before set_score)}}
static func _abilities(doc: Dictionary, rs: RuleSet, effects: Array) -> Dictionary:
	var sheet := sheet_of(doc)
	var base: Dictionary = sheet.get("abilities_base", {}) if sheet.get("abilities_base") is Dictionary else {}
	if base.is_empty() and doc.get("abilities") is Dictionary and not sheet.has("abilities_base"):
		base = doc["abilities"]
	var amax := Store.i(rs.core("ability_max", 20), 20) if rs != null else 20
	var out := {}
	var caps := {}
	for a: String in ABILITIES:
		var s := Store.i(base.get(a, 10), 10)
		out[a] = {"score": s, "base": s, "parts": [{"src": "base", "v": s}]}
		caps[a] = amax
	if rs != null and not bool(sheet.get("abilities_final", false)):
		for b: Variant in rs.adapter.ability_bonuses(doc, rs):
			_inc(out, str(b["ability"]), int(b["value"]), amax, str(b["src"]))
	# increases in the order they were gained (character level), a lower cap first on the same level: an ASI taken at
	# level 4 (cap 20) must not be cut by a feature with a higher cap that is collected earlier (Primal Champion, Epic Boon)
	var incs: Array = []
	for rec: Dictionary in effects:
		var e: Dictionary = rec["e"]
		if str(e.get("op", "")) != "asi" or not (e.get("inc") is Dictionary):
			continue
		var cap := Store.i(e.get("cap"), amax) if e.get("cap") != null else amax
		incs.append({"rec": rec, "cap": cap, "level": int(rec.get("level", 0)), "i": incs.size()})
	incs.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
		if int(x["level"]) != int(y["level"]):
			return int(x["level"]) < int(y["level"])
		if int(x["cap"]) != int(y["cap"]):
			return int(x["cap"]) < int(y["cap"])
		return int(x["i"]) < int(y["i"]))
	for inc: Dictionary in incs:
		var rec: Dictionary = inc["rec"]
		var e: Dictionary = rec["e"]
		var cap: int = inc["cap"]
		for a: Variant in e["inc"]:
			if str(a) in ABILITIES:
				caps[str(a)] = maxi(int(caps[str(a)]), cap)
				_inc(out, str(a), Store.i(e["inc"][a]), cap, str(rec["src"]))
	for a: String in ABILITIES:
		out[a]["over"] = int(out[a]["score"]) > int(caps[a])
		out[a]["cap"] = caps[a]
	for rec: Dictionary in effects:
		var e: Dictionary = rec["e"]
		if str(e.get("op", "")) != "set_score":
			continue
		var a := str(e.get("ability", ""))
		if not (a in ABILITIES):
			continue
		var v := Store.i(e.get("value", 0))
		if v > int(out[a]["score"]):
			(out[a]["parts"] as Array).append({"src": str(rec["src"]), "v": v - int(out[a]["score"]), "set": v})
			out[a]["score"] = v
	# "score" stays the rule value (override rule values compare against it); "value" and "mod" follow an ability override
	# (import / foreign / manual), so saves, skills, attacks, AC, speed and the spell DC use the score the sheet shows
	var ov: Dictionary = sheet.get("overrides", {}) if sheet.get("overrides") is Dictionary else {}
	for a: String in ABILITIES:
		var val := int(out[a]["score"])
		var o: Variant = ov.get("ability." + a)
		if o is Dictionary:
			var ev: Variant = override_effective(o, val)
			if ev is int or ev is float:
				val = int(ev)
		out[a]["value"] = val
		out[a]["mod"] = ability_mod(val)
	return out


static func _inc(out: Dictionary, a: String, v: int, cap: int, src: String) -> void:
	if not out.has(a) or v == 0:
		return
	var cur := int(out[a]["score"])
	var nv := cur + v
	if v > 0:
		nv = mini(nv, maxi(cur, cap))
	if nv != cur:
		out[a]["score"] = nv
		(out[a]["parts"] as Array).append({"src": src, "v": nv - cur})


## Proficiencies: effect profs + profs_extra − profs_removed. Skills: {skill: 1 | 2}.
static func _profs(sheet: Dictionary, rs: RuleSet, effects: Array) -> Dictionary:
	var pr := {"skills": {}, "saves": {}, "armor": {}, "weapons": {}, "weapon_items": {}, "tools": {}, "languages": {}, "languages_free": []}
	var expertise: Array = []
	for rec: Dictionary in effects:
		var e: Dictionary = rec["e"]
		match str(e.get("op", "")):
			"prof":
				_prof(pr, str(e.get("kind", "")), str(e.get("key", "")), rs)
			"expertise":
				expertise.append(str(e.get("key", "")))
	var extra: Dictionary = sheet.get("profs_extra", {}) if sheet.get("profs_extra") is Dictionary else {}
	var sk: Variant = extra.get("skills", {})
	if sk is Dictionary:
		for s: Variant in sk:
			var v: Variant = sk[s]
			var lvl := Store.i((v as Dictionary).get("level", 1), 1) if v is Dictionary else (Store.i(v, 1) if not (v is bool) else 1)
			pr["skills"][str(s)] = maxi(int(pr["skills"].get(str(s), 0)), clampi(lvl, 1, 2))
	elif sk is Array:
		for s: Variant in sk:
			var key := str((s as Dictionary).get("key", "")) if s is Dictionary else str(s)
			pr["skills"][key] = maxi(int(pr["skills"].get(key, 0)), 1)
	for kind: String in ["saves", "armor", "weapons", "tools"]:
		for v: Variant in _arr(extra.get(kind)):
			var key := str((v as Dictionary).get("key", "")) if v is Dictionary else str(v)
			_prof(pr, kind.trim_suffix("s") if kind != "saves" else "save", key, rs)
	for v: Variant in _arr(extra.get("languages")):
		var key := str((v as Dictionary).get("key", "")) if v is Dictionary else str(v)
		if rs != null and rs.list_values("languages").has(key):
			pr["languages"][key] = true
		elif not key.strip_edges().is_empty() and not (key in pr["languages_free"]):
			(pr["languages_free"] as Array).append(key)
	# expertise needs proficiency first: an expertise pick in an untrained skill gives nothing (and is an invalid choice)
	var trained: Dictionary = (pr["skills"] as Dictionary).duplicate()
	pr["expertise_from"] = trained.keys() + (pr["tools"] as Dictionary).keys()
	for k: String in expertise:
		if trained.has(k):
			pr["skills"][k] = 2
	var removed: Dictionary = sheet.get("profs_removed", {}) if sheet.get("profs_removed") is Dictionary else {}
	for v: Variant in _arr(removed.get("saves")):
		(pr["saves"] as Dictionary).erase(str((v as Dictionary).get("key", "")) if v is Dictionary else str(v))
	return pr


static func _prof(pr: Dictionary, kind: String, key: String, _rs: RuleSet) -> void:
	if key.is_empty():
		return
	match kind:
		"skill":
			pr["skills"][key] = maxi(int(pr["skills"].get(key, 0)), 1)
		"save":
			pr["saves"][key] = true
		"armor":
			pr["armor"][key] = true
		"weapon":
			if key in ["simple", "martial"]:
				pr["weapons"][key] = true
			else:
				pr["weapon_items"][key] = true
		"tool":
			pr["tools"][key] = true
		"language":
			pr["languages"][key] = true


## Sorts the non-ability effects: bonuses per target (gated effects whose gates fail are left out; attack-dependent ones
## go to attack_mods), set_min, speed modes, AC formulas, resources, spells, extra lists, resistances, situational rows.
static func _sort_effects(effects: Array, ns: Dictionary, st: Dictionary) -> Dictionary:
	var acc := {"bonus": {}, "set_min": {}, "speeds": {}, "ac_formulas": [], "resources": [], "spells": [], "spells_extra": {},
		"resist": {}, "immune": {}, "cond_immune": {}, "masteries": {}, "situational": {}, "rest_grants": [], "notes": [],
		"attack_mods": [], "half": [], "flags": {}, "spell_mods": []}
	for rec: Dictionary in effects:
		var e: Dictionary = rec["e"]
		ns["plus"] = int(rec.get("plus", 0))
		var src := str(rec["src"])
		match str(e.get("op", "")):
			"bonus":
				var t := str(e.get("target", ""))
				var v := RuleEffects.value(e.get("value", 0), ns)
				if t.begins_with("attack.") or t.begins_with("damage.") or RuleEffects.attack_gated(e.get("when")):
					acc["attack_mods"].append({"target": t, "v": v, "when": e.get("when", []), "item": str(rec.get("item", "")), "src": src})
					continue
				if not RuleEffects.gates_ok(e.get("when"), st):
					continue
				if t == "hp_per_level":
					v *= int(ns["level"])
				if not (acc["bonus"] as Dictionary).has(t):
					acc["bonus"][t] = []
				(acc["bonus"][t] as Array).append({"src": src, "v": v})
			"set_min":
				if RuleEffects.gates_ok(e.get("when"), st):
					var t2 := str(e.get("target", ""))
					acc["set_min"][t2] = maxi(int(acc["set_min"].get(t2, 0)), RuleEffects.value(e.get("value", 0), ns))
			"speed":
				var m := str(e.get("mode", ""))
				var sv: Variant = e.get("value", 0)
				acc["speeds"][m] = sv if sv is String else RuleEffects.value(sv, ns)
			"ac_formula":
				(acc["ac_formulas"] as Array).append({"e": e, "src": src})
			"resource":
				var mx := RuleEffects.value(e.get("max", 0), ns)
				if e.has("min"):
					mx = maxi(mx, RuleEffects.value(e["min"], ns))
				# a later resource with the same id replaces the earlier one (Font of Inspiration: Bardic Inspiration now
				# also comes back on a short rest); the larger maximum stays
				var res := {"id": str(e.get("id", "")), "max": mx, "reset": str(e.get("reset", "long")), "src": src}
				var dup := -1
				for i in (acc["resources"] as Array).size():
					if str(acc["resources"][i]["id"]) == res["id"]:
						dup = i
				if dup >= 0:
					res["max"] = maxi(mx, int(acc["resources"][dup]["max"]))
					acc["resources"][dup] = res
				else:
					(acc["resources"] as Array).append(res)
			"spell":
				if Store.i(e.get("at", 1), 1) <= maxi(1, int(ns["level"])):
					(acc["spells"] as Array).append({"e": e, "src": src, "class": str(rec.get("class", "")), "owner": str(rec.get("owner", ""))})
			"spell_list_extra":
				var c := str(e.get("class", ""))
				if not (acc["spells_extra"] as Dictionary).has(c):
					acc["spells_extra"][c] = []
				(acc["spells_extra"][c] as Array).append_array(_arr(e.get("refs")))
			"resist", "immune", "cond_immune":
				acc[str(e["op"])][str(e.get("key", ""))] = true
			"_mastery":
				acc["masteries"][str(e.get("key", ""))] = true
			"half_prof":
				(acc["half"] as Array).append(e)
			"flag":
				acc["flags"][str(e.get("key", ""))] = true
			"situational":
				var t3 := str(e.get("target", ""))
				if not (acc["situational"] as Dictionary).has(t3):
					acc["situational"][t3] = []
				(acc["situational"][t3] as Array).append({"src": src, "text": RuleSet.localized(e.get("text", ""), ""),
					"adv": str(e.get("adv", ""))})
			"rest_grant":
				(acc["rest_grants"] as Array).append({"what": str(e.get("what", "")), "on": str(e.get("on", "long_rest")), "src": src})
			"note":
				(acc["notes"] as Array).append({"src": src, "text": RuleSet.localized(e.get("text", ""), "")})
				if e.get("spell_mod") is Dictionary and (e["spell_mod"] as Dictionary).has("damage"):
					var sm: Dictionary = e["spell_mod"]
					(acc["spell_mods"] as Array).append({"refs": _arr(sm.get("refs", [sm.get("ref", "")])), "v": RuleEffects.value(sm["damage"], ns),
						"src": src})
	ns["plus"] = 0
	return acc


## Half proficiency (Jack of All Trades, Remarkable Athlete) per ability -> {check: {a: v}, skill: {a: v}}: `check` for raw
## ability checks and Initiative, `skill` for skills without proficiency. An effect's target "skills_unproficient" (2024 Jack
## of All Trades) leaves raw checks out; `abilities` narrows it, `round: "up"` rounds half the bonus up. The best one counts.
static func _half_prof(effects: Array, pb: int) -> Dictionary:
	var out := {"check": {}, "skill": {}}
	for a: String in ABILITIES:
		out["check"][a] = 0
		out["skill"][a] = 0
	for e: Dictionary in effects:
		var v := ceili(pb / 2.0) if str(e.get("round", "down")) == "up" else pb / 2
		var abs_list: Array = _arr(e.get("abilities")) if not _arr(e.get("abilities")).is_empty() else ABILITIES
		var raw := str(e.get("target", "checks_unproficient")) != "skills_unproficient"
		for a: Variant in abs_list:
			if not (str(a) in ABILITIES):
				continue
			out["skill"][str(a)] = maxi(int(out["skill"][str(a)]), v)
			if raw:
				out["check"][str(a)] = maxi(int(out["check"][str(a)]), v)
	return out


## Equipped body armor and shield: {armor: item, armor_data, shield: item, shield_data}.
static func _worn(sheet: Dictionary, rs: RuleSet) -> Dictionary:
	var out := {"armor": {}, "armor_data": {}, "shield": {}, "shield_data": {}}
	for it: Variant in _arr(sheet.get("items")):
		if not (it is Dictionary) or not bool((it as Dictionary).get("equipped", false)):
			continue
		var ad := armor_of(it, rs)
		if ad.is_empty():
			continue
		var cat := str(ad.get("cat", ""))
		if cat == "shield" and (out["shield"] as Dictionary).is_empty():
			out["shield"] = it
			out["shield_data"] = ad
		elif cat in ARMOR_CATS and (out["armor"] as Dictionary).is_empty():
			out["armor"] = it
			out["armor_data"] = ad
	return out


## Armor data of an item: item:<armor>, or a magic item whose base is an armor ("item:<slug>" in the data or on the item).
static func armor_of(item: Dictionary, rs: RuleSet) -> Dictionary:
	return _base_row(item, rs, "armor")


## Weapon data of an item (as armor_of).
static func weapon_of(item: Dictionary, rs: RuleSet) -> Dictionary:
	return _base_row(item, rs, "weapons")


static func _base_row(item: Dictionary, rs: RuleSet, table: String) -> Dictionary:
	if rs == null:
		return {}
	var ref := str(item.get("ref", ""))
	var slug := ""
	if ref.begins_with("item:"):
		slug = ref.substr(5)
	elif ref.begins_with("magic_item:"):
		var b := str(item.get("base", ""))
		if b.is_empty():
			b = str(rs.magic_item(ref.substr(11)).get("base", ""))
		slug = b.trim_prefix("item:")
	if slug.is_empty():
		return {}
	return rs.armor(slug) if table == "armor" else rs.weapon(slug)


static func base_slug(item: Dictionary, rs: RuleSet) -> String:
	var ref := str(item.get("ref", ""))
	if ref.begins_with("item:"):
		return ref.substr(5)
	if ref.begins_with("magic_item:") and rs != null:
		var b := str(item.get("base", ""))
		if b.is_empty():
			b = str(rs.magic_item(ref.substr(11)).get("base", ""))
		return b.trim_prefix("item:")
	return ""


## AC: the best candidate formula + shield + ac bonuses. A shield without training adds nothing in 2024 (2014: the shield
## still counts; the penalty is disadvantage and no spellcasting, shown as a warning).
static func _ac(worn: Dictionary, mods: Dictionary, acc: Dictionary, rs: RuleSet, pr: Dictionary = {}) -> Dictionary:
	var armor: Dictionary = worn["armor_data"]
	var has_shield := not (worn["shield"] as Dictionary).is_empty()
	var shield_ac := has_shield and not (rs.adapter.shield_needs_training() and pr.get("armor") is Dictionary
		and not (pr["armor"] as Dictionary).has("shield"))
	var cands: Array = []
	if not armor.is_empty():
		var parts: Array = [{"src": "item:" + base_slug(worn["armor"], rs), "v": Store.i(armor.get("base", 10), 10)}]
		if bool(armor.get("dex", false)):
			var dm := int(mods["dex"])
			if armor.get("dex_max") != null:
				dm = mini(dm, Store.i(armor["dex_max"]))
			parts.append({"src": "dex", "v": dm})
		cands.append({"formula": "armor", "value": _sum(parts), "parts": parts, "shield": true})
	else:
		var p0: Array = [{"src": "base", "v": 10}, {"src": "dex", "v": mods["dex"]}]
		cands.append({"formula": "unarmored", "value": _sum(p0), "parts": p0, "shield": true})
		for f: Dictionary in acc["ac_formulas"]:
			var e: Dictionary = f["e"]
			if not bool(e.get("shield", true)) and has_shield:
				continue
			var parts2: Array = [{"src": str(f["src"]), "v": Store.i(e.get("base", 10), 10)}]
			for a: Variant in _arr(e.get("add")):
				parts2.append({"src": str(a), "v": int(mods.get(str(a), 0))})
			cands.append({"formula": str(f["src"]), "value": _sum(parts2), "parts": parts2, "shield": bool(e.get("shield", true))})
	for f: Dictionary in acc["ac_formulas"]:
		# a formula without no_armor (e.g. a natural armor) also counts while wearing armor
		var e2: Dictionary = f["e"]
		if not armor.is_empty() and not bool(e2.get("no_armor", true)):
			var parts3: Array = [{"src": str(f["src"]), "v": Store.i(e2.get("base", 10), 10)}]
			for a: Variant in _arr(e2.get("add")):
				parts3.append({"src": str(a), "v": int(mods.get(str(a), 0))})
			cands.append({"formula": str(f["src"]), "value": _sum(parts3), "parts": parts3, "shield": bool(e2.get("shield", true))})
	var best: Dictionary = cands[0]
	for c: Dictionary in cands:
		if int(c["value"]) > int(best["value"]):
			best = c
	var parts_out: Array = (best["parts"] as Array).duplicate()
	if shield_ac and bool(best["shield"]):
		parts_out.append({"src": "item:" + base_slug(worn["shield"], rs), "v": Store.i((worn["shield_data"] as Dictionary).get("bonus", 2), 2)})
	parts_out.append_array(_parts(acc["bonus"], "ac"))
	return {"value": _sum(parts_out), "formula": best["formula"], "parts": parts_out,
		"candidates": cands.map(func(c: Dictionary) -> Dictionary: return {"formula": c["formula"], "value": c["value"]})}


static func _speed(sheet: Dictionary, rs: RuleSet, acc: Dictionary, worn: Dictionary, str_score: int) -> Dictionary:
	var sp := _dict(sheet.get("species"))
	var sd := rs.species(str(sp.get("ref", "")))
	var ld := rs.lineage(str(sp.get("lineage", "")), str(sp.get("ref", ""))) if not str(sp.get("lineage", "")).is_empty() else {}
	var modes := {"walk": 30, "climb": 0, "swim": 0, "fly": 0, "burrow": 0}
	for src: Dictionary in [sd, ld]:
		var v: Variant = src.get("speed")
		if v is int or v is float:
			modes["walk"] = int(v)
		elif v is Dictionary:
			for m: Variant in v:
				if modes.has(str(m)):
					modes[str(m)] = Store.i(v[m])
	var parts: Array = [{"src": "species", "v": modes["walk"]}]
	parts.append_array(_parts(acc["bonus"], "speed"))
	parts.append_array(_parts(acc["bonus"], "speed.walk"))
	var armor: Dictionary = worn["armor_data"]
	if Store.i(armor.get("str", 0)) > str_score and not (acc["flags"] as Dictionary).has("ignore_armor_str"):
		parts.append({"src": "armor_str", "v": -10})
	var walk := maxi(0, _sum(parts))
	walk = maxi(walk, int((acc["set_min"] as Dictionary).get("speed", 0)))
	walk = maxi(walk, int((acc["set_min"] as Dictionary).get("speed.walk", 0)))
	var out := {"walk": walk, "parts": parts}
	for m: String in ["climb", "swim", "fly", "burrow"]:
		var v2 := int(modes[m])
		var ov: Variant = (acc["speeds"] as Dictionary).get(m)
		if ov is String and (ov as String).begins_with("="):
			v2 = maxi(v2, walk if (ov as String).substr(1) == "walk" else int(modes.get((ov as String).substr(1), 0)))
		elif ov != null:
			v2 = maxi(v2, int(ov))
		v2 += _sum(_parts(acc["bonus"], "speed." + m))
		v2 = maxi(v2, int((acc["set_min"] as Dictionary).get("speed." + m, 0)))
		out[m] = v2
	return out


## Hit point maximum: level 1 = the die, later levels by hp_how (avg/legacy = die/2+1, roll/max/manual = stored value),
## + CON modifier per level (current CON: changes are retroactive), + hp_per_level / hp_flat bonuses; 2014 exhaustion 4
## halves it. No levels → null (the projection leaves hp_max untouched).
static func _hp(sheet: Dictionary, rs: RuleSet, con: int, level: int, bonus: Dictionary, ex: Dictionary) -> Dictionary:
	var levels := _arr(sheet.get("levels"))
	if levels.is_empty():
		return {"value": null, "parts": []}
	var dice_total := 0
	var first := 0
	var i := 0
	var min_l := rs.adapter.hp_level_min()
	var con_total := 0
	for row: Variant in levels:
		if not (row is Dictionary):
			continue
		var die := Store.i(rs.klass(str((row as Dictionary).get("class", ""))).get("hd", 8), 8)
		var how := str((row as Dictionary).get("hp_how", "avg"))
		var v := 0
		if i == 0 or how == "first":
			v = die
		elif how in ["roll", "max", "manual"]:
			v = Store.i((row as Dictionary).get("hp", hp_avg(die)), hp_avg(die))
		else:
			v = hp_avg(die)
		# every level gives at least 1 HP, also with a negative CON modifier
		var gain := maxi(min_l, v + con)
		con_total += gain - v
		if i == 0:
			first = v
		else:
			dice_total += v
		i += 1
	var parts: Array = [{"src": "level:1", "v": first}]
	if i > 1:
		parts.append({"src": "levels", "v": dice_total})
	parts.append({"src": "con", "v": con_total})
	parts.append_array(_parts(bonus, "hp_per_level"))
	parts.append_array(_parts(bonus, "hp_flat"))
	var total := _sum(parts)
	if bool(ex.get("hp_half", false)):
		var half := total / 2
		parts.append({"src": "exhaustion:%d" % int(ex.get("level", 4)), "v": half - total})
		total = half
	return {"value": maxi(1, total), "parts": parts, "level": level}


static func _spellcasting(d: Dictionary, doc: Dictionary, rs: RuleSet, levels_map: Dictionary, subclasses: Dictionary, mods: Dictionary,
		pb: int, bonus: Dictionary, names: Callable, acc: Dictionary, char_level: int) -> void:
	var sheet := sheet_of(doc)
	var sc: Array = []
	var best_dc: Variant = null
	var best_atk: Variant = null
	var dc_b := _sum(_parts(bonus, "spell_dc"))
	var atk_b := _sum(_parts(bonus, "spell_attack"))
	var by_class := {}
	for c: Variant in levels_map:
		var cls := str(c)
		var cast := rs.cast_of(cls)
		if cast.is_empty():
			var sub_cast: Variant = rs.subclass(str(subclasses.get(cls, ""))).get("cast", {})
			cast = sub_cast if sub_cast is Dictionary else {}
		if cast.is_empty():
			continue
		var lv := int(levels_map[cls])
		var a := str(cast.get("ability", "int"))
		var mod := int(mods.get(a, 0))
		var own := rs.class_slots(cls, lv)
		var max_level := own.size()
		if str(cast.get("type", "")) == "pact":
			max_level = int(Multiclass.pact({cls: lv}, rs)["level"])
		var row := {"class": cls, "name": names.call("class", cls), "ability": a, "mod": mod, "dc": 8 + pb + mod + dc_b,
			"attack": pb + mod + atk_b, "cantrips_max": rs.adapter.cantrips_max(rs, cls, lv),
			"prepared_max": rs.adapter.prepared_max(rs, cls, lv, mod), "known_max": rs.adapter.known_max(rs, cls, lv),
			"list": str(cast.get("list", cls)), "max_level": max_level, "type": str(cast.get("type", "")),
			"prepares": bool(cast.get("prepares", false)), "spellbook": (cls == "wizard" and rs.edition == "2014") or bool(cast.get("spellbook", false))}
		sc.append(row)
		by_class[cls] = row
		if best_dc == null or int(row["dc"]) > int(best_dc):
			best_dc = row["dc"]
		if best_atk == null or int(row["attack"]) > int(best_atk):
			best_atk = row["attack"]
	d["spellcasting"] = sc
	d["spell_dc"] = best_dc if best_dc != null else 0
	d["spell_attack"] = best_atk if best_atk != null else 0
	var slots_max := Multiclass.slots(levels_map, rs, subclasses)
	var used: Dictionary = sheet.get("slots_used", {}) if sheet.get("slots_used") is Dictionary else {}
	var slots: Array = []
	for i in slots_max.size():
		slots.append({"level": i + 1, "max": int(slots_max[i]), "used": Store.i(used.get(str(i + 1), 0))})
	d["slots"] = slots
	var pact := Multiclass.pact(levels_map, rs)
	pact["used"] = Store.i(sheet.get("pact_used", 0))
	d["pact"] = pact
	d["spells_extra"] = acc["spells_extra"]
	# spell rows: the sheet's spells, then spells granted by effects (always prepared)
	var tier := rs.adapter.cantrip_tier(maxi(1, char_level))
	var rows: Array = []
	var seen := {}
	for s: Variant in _arr(sheet.get("spells")):
		if not (s is Dictionary):
			continue
		var sd: Dictionary = s
		var ref := str(sd.get("ref", ""))
		var cls := str(sd.get("class", ""))
		var state := str(sd.get("state", "prepared"))
		rows.append(_spell_row(rs, ref, str(sd.get("name", "")), cls, state, state == "always", str(sd.get("src", "class")), tier, names, by_class))
		seen["%s|%s" % [ref, cls]] = rows.size() - 1
	for g: Dictionary in acc["spells"]:
		var e: Dictionary = g["e"]
		var ref2 := str(e.get("ref", ""))
		var cls2 := str(g["class"])
		var k := "%s|%s" % [ref2, cls2]
		if seen.has(k):
			var r: Dictionary = rows[int(seen[k])]
			r["always"] = true
			r["state"] = "always"
			continue
		var row2 := _spell_row(rs, ref2, "", cls2, "always", true, str(g["src"]), tier, names, by_class)
		var ab := str(e.get("ability", ""))
		if ab.begins_with("choice:"):
			var ch := RuleEffects.chosen(sheet, ab.substr(7))
			ab = str(ch[0]) if not ch.is_empty() else ""
		if ab in ABILITIES:
			row2["ability"] = ab
			row2["dc"] = 8 + pb + int(mods[ab]) + dc_b
			row2["attack_bonus"] = pb + int(mods[ab]) + atk_b
		if e.get("uses") != null:
			row2["uses"] = e["uses"]
		rows.append(row2)
		seen[k] = rows.size() - 1
	# spell_mod damage (Agonizing Blast: + Charisma modifier to the chosen cantrip; to each beam's roll of Eldritch Blast,
	# whose row keeps the dice of one beam and the number of beams in "beams")
	for r3: Dictionary in rows:
		var add := 0
		var parts: Array = []
		for m: Dictionary in (acc.get("spell_mods", []) as Array):
			if str(r3["ref"]) in (m["refs"] as Array).map(func(x: Variant) -> String: return str(x)):
				add += int(m["v"])
				parts.append({"src": m["src"], "v": m["v"]})
		if not parts.is_empty() and not str(r3.get("damage", "")).is_empty():
			r3["damage"] = _dmg(str(r3["damage"]), add)
			r3["roll"] = r3["damage"]
			r3["damage_parts"] = parts
	d["spells"] = rows


static func _spell_row(rs: RuleSet, ref: String, name: String, cls: String, state: String, always: bool, src: String, tier: int,
		names: Callable, by_class: Dictionary) -> Dictionary:
	var sd := rs.spell(ref)
	var dmg: Variant = sd.get("damage", {})
	var dice := ""
	var dtype := ""
	var beams := 1
	if dmg is Dictionary:
		dice = str((dmg as Dictionary).get("dice", ""))
		dtype = str((dmg as Dictionary).get("type", ""))
		if str((dmg as Dictionary).get("scale", "")) == "cantrip" and Store.i(sd.get("level", 0)) == 0:
			dice = scale_dice(dice, tier)
		elif str((dmg as Dictionary).get("scale", "")) == "beams" and Store.i(sd.get("level", 0)) == 0:
			beams = maxi(1, tier)          # Eldritch Blast: more separate beams, each with the base dice
	var cast: Dictionary = by_class.get(cls, {})
	var row := {"ref": ref, "name": name if not name.is_empty() or ref.is_empty() else str(names.call("spell", ref)),
		"level": Store.i(sd.get("level", 0)), "class": cls, "state": state, "always": always, "src": src,
		"school": str(sd.get("school", "")), "concentration": bool(sd.get("concentration", false)), "ritual": bool(sd.get("ritual", false)),
		"attack": sd.get("attack", false), "save": str(sd.get("save", "")), "damage": dice, "damage_type": dtype, "roll": dice,
		"known": not sd.is_empty(), "ok": true, "issue": ""}
	if beams > 1:
		row["beams"] = beams
	if not cast.is_empty():
		row["ability"] = cast["ability"]
		row["dc"] = cast["dc"]
		row["attack_bonus"] = cast["attack"]
	return row


## "1d10" × 2 → "2d10"; anything else unchanged.
static func scale_dice(dice: String, mul: int) -> String:
	var m := RegEx.create_from_string("^(\\d+)d(\\d+)(.*)$").search(dice.strip_edges())
	if m == null or mul <= 1:
		return dice
	return "%dd%s%s" % [m.get_string(1).to_int() * mul, m.get_string(2), m.get_string(3)]


static func _attacks(sheet: Dictionary, rs: RuleSet, mods: Dictionary, pb: int, pr: Dictionary, acc: Dictionary, _ns: Dictionary,
		d: Dictionary, names: Callable) -> Array:
	var out: Array = []
	var has_mastery := rs.adapter.has_mastery()
	for it: Variant in _arr(sheet.get("items")):
		if not (it is Dictionary) or not bool((it as Dictionary).get("equipped", false)):
			continue
		var item: Dictionary = it
		var w := weapon_of(item, rs)
		if w.is_empty():
			continue
		var slug := base_slug(item, rs)
		var props: Array = _arr(w.get("props"))
		var kind := str(w.get("kind", "melee"))
		var ab := "dex" if kind == "ranged" else "str"
		if "finesse" in props:
			ab = "dex" if int(mods["dex"]) > int(mods["str"]) else "str"
		var prof := (pr["weapons"] as Dictionary).has(str(w.get("cat", ""))) or (pr["weapon_items"] as Dictionary).has(slug)
		var st := {"ranged": kind == "ranged", "melee": kind == "melee", "one_handed_melee": kind == "melee" and not ("two-handed" in props)}
		var uid := str(item.get("uid", ""))
		var ap: Array = [{"src": "mod", "v": mods[ab]}]
		if prof:
			ap.append({"src": "pb", "v": pb})
		var dp: Array = [{"src": "mod", "v": mods[ab]}]
		var active := bool(RuleEffects.item_state(item, rs)["active"])
		for m: Dictionary in acc["attack_mods"]:
			var t := str(m["target"])
			var scope := t.get_slice(".", 1)
			if t.begins_with("attack.") or t.begins_with("damage."):
				if scope == "self" and (str(m["item"]) != uid or not active):
					continue
				if (scope == "melee" and kind != "melee") or (scope == "ranged" and kind != "ranged"):
					continue
				if not RuleEffects.gates_ok(m["when"], st):
					continue
				(ap if t.begins_with("attack.") else dp).append({"src": m["src"], "v": m["v"]})
		var bonus := _sum(ap)
		var db := _sum(dp)
		var die := str(w.get("die", "1d4"))
		var vers := str(w.get("versatile", ""))
		var row := {"uid": uid, "name": str(item.get("name", "")) if not str(item.get("name", "")).is_empty() else str(names.call("item", str(item.get("ref", "")))),
			"ref": str(item.get("ref", "")), "kind": kind, "bonus": bonus, "parts": ap, "damage": _dmg(die, db), "damage_parts": dp,
			"damage_type": str(w.get("type", "")), "versatile": _dmg(vers, db) if not vers.is_empty() else "",
			"range": w.get("range", ""), "props": props, "prof": prof, "roll": "1d20%s" % _signed(bonus), "damage_roll": _dmg(die, db),
			"notes": str(item.get("notes", ""))}
		if has_mastery:
			row["mastery"] = str(w.get("mastery", ""))
			row["mastery_on"] = (acc["masteries"] as Dictionary).has(slug)
		out.append(row)
	for a: Variant in _arr(sheet.get("attacks_extra")):
		if a is Dictionary:
			out.append(_extra_attack(a))
	# attack cantrips and spells with an attack roll
	for s: Dictionary in d.get("spells", []):
		var atk: Variant = s.get("attack", false)
		if (atk is bool and not atk) or (atk is String and (atk as String).is_empty()) or str(s.get("damage", "")).is_empty():
			continue
		if not (s.get("level", 0) == 0 or str(s.get("state", "")) in ["prepared", "always", "known"]):
			continue
		var b2 := int(s.get("attack_bonus", d.get("spell_attack", 0)))
		var srow := {"uid": "spell:" + str(s["ref"]), "name": s["name"], "ref": "spell:" + str(s["ref"]), "kind": "spell", "bonus": b2,
			"damage": s["damage"], "damage_type": s.get("damage_type", ""), "range": "", "props": [], "roll": "1d20%s" % _signed(b2),
			"damage_roll": s["damage"], "notes": ""}
		if int(s.get("beams", 1)) > 1:
			srow["beams"] = int(s["beams"])     # one attack roll and one damage roll per beam
		out.append(srow)
	return out


static func _extra_attack(a: Dictionary) -> Dictionary:
	var b := str(a.get("bonus", "")).strip_edges().replace("+", "")
	var bonus := b.to_int() if b.is_valid_int() else 0
	return {"uid": str(a.get("uid", "")), "name": str(a.get("name", "")), "ref": "", "kind": "manual", "bonus": bonus,
		"damage": str(a.get("damage", "")), "damage_type": "", "range": "", "props": [], "roll": "1d20%s" % _signed(bonus),
		"damage_roll": str(a.get("damage", "")).get_slice(" ", 0), "notes": str(a.get("notes", ""))}


static func _dmg(die: String, b: int) -> String:
	return die + (_signed(b) if b != 0 else "")


static func _signed(v: int) -> String:
	return "+%d" % v if v >= 0 else "%d" % v


static func _features(d: Dictionary, sheet: Dictionary, rs: RuleSet, levels_map: Dictionary, subclasses: Dictionary, acc: Dictionary,
		names: Callable, _ns: Dictionary) -> void:
	var res_by_id := {}
	for r: Dictionary in acc["resources"]:
		res_by_id[str(r["id"])] = r
	var used: Dictionary = sheet.get("resources", {}) if sheet.get("resources") is Dictionary else {}
	var feats: Array = []
	var res_ids := {}
	for c: Variant in levels_map:
		var cls := str(c)
		for l in range(1, int(levels_map[cls]) + 1):
			for fid: Variant in _arr(rs.class_row(cls, l).get("f")):
				feats.append(_feature_row(rs, str(fid), "class:" + cls, l, {"kind": "class", "slug": cls}, res_by_id, used, names, res_ids,
					_dict(acc.get("choice_ids"))))
		var sub := str(subclasses.get(cls, ""))
		var fs: Variant = rs.subclass(sub).get("features", {})
		if fs is Dictionary:
			var keys: Array = (fs as Dictionary).keys()
			keys.sort_custom(func(x: Variant, y: Variant) -> bool: return Store.i(x) < Store.i(y))
			for key: Variant in keys:
				if Store.i(key) <= int(levels_map[cls]):
					for fid: Variant in _arr(fs[key]):
						feats.append(_feature_row(rs, str(fid), "subclass:" + sub, Store.i(key), {"kind": "subclass", "slug": sub}, res_by_id, used, names,
							res_ids, _dict(acc.get("choice_ids"))))
	d["features"] = feats
	var traits: Array = []
	var sp := _dict(sheet.get("species"))
	var sp_ref := str(sp.get("ref", ""))
	for t: Variant in _arr(rs.species(sp_ref).get("traits")):
		traits.append({"id": str(t), "name": names.call("feature", str(t)), "src": "species:" + sp_ref})
	var lin := str(sp.get("lineage", ""))
	if not lin.is_empty():
		for t: Variant in _arr(rs.lineage(lin, sp_ref).get("traits")):
			traits.append({"id": str(t), "name": names.call("feature", str(t)), "src": "lineage:" + lin})
	d["traits"] = traits
	var resources: Array = []
	for r: Dictionary in acc["resources"]:
		var rid := str(r["id"])
		resources.append({"id": rid, "name": names.call("feature", rid), "max": r["max"], "used": Store.i(_dict(used.get(rid)).get("used", 0)),
			"reset": r["reset"], "src": r["src"]})
	d["resources"] = resources


static func _feature_row(rs: RuleSet, fid: String, src: String, level: int, text_ref: Dictionary, res_by_id: Dictionary, used: Dictionary,
		names: Callable, res_ids: Dictionary, cids: Dictionary = {}) -> Dictionary:
	var row := {"id": fid, "name": names.call("feature", fid), "src": src, "level": level, "text_ref": text_ref, "choice": "", "choices": []}
	var f := rs.feature(fid)
	for e: Variant in _arr(f.get("effects")):
		if e is Dictionary and str((e as Dictionary).get("op", "")) == "resource":
			var rid := str((e as Dictionary).get("id", ""))
			if res_by_id.has(rid) and not res_ids.has(rid):
				res_ids[rid] = true
				var r: Dictionary = res_by_id[rid]
				row["uses"] = {"max": r["max"], "used": Store.i(_dict(used.get(rid)).get("used", 0)), "reset": r["reset"]}
		if e is Dictionary and str((e as Dictionary).get("op", "")) == "choose":
			# every choice point of the feature that exists now (level-gated ones only from their level on)
			var cid := str((e as Dictionary).get("id", ""))
			if cids.is_empty() or cids.has(cid):
				(row["choices"] as Array).append(cid)
	row["choice"] = str(row["choices"][0]) if not (row["choices"] as Array).is_empty() else ""
	return row


## The chosen options (choose kind "feature" of option features: invocations, metamagic, pact boons, fighting styles …):
## [{ref, name, text (its note in the UI language), choice, group, owner, class, copy, sub: [{id, kind, values}]}] – sub are
## the option's own choices (the cantrip of Agonizing Blast, the feat of Lessons of the First Ones) of that copy.
static func _options(opts: Array, sheet: Dictionary, rs: RuleSet, names: Callable, cids: Dictionary) -> Array:
	var out: Array = []
	for o: Dictionary in opts:
		var ref := str(o["ref"])
		var fd := rs.feature(ref)
		var text := ""
		var sub: Array = []
		var effs := _arr(fd.get("effects"))
		if int(o.get("copy", 1)) > 1:
			effs = RuleEffects.copy_effects(effs, int(o["copy"]))
		for e: Variant in effs:
			if not (e is Dictionary):
				continue
			match str((e as Dictionary).get("op", "")):
				"note":
					if text.is_empty():
						text = RuleSet.localized(e.get("text", ""), "")
				"choose":
					var cid := str(e.get("id", ""))
					if cids.has(cid):
						sub.append({"id": cid, "kind": str(e.get("kind", "")), "values": RuleEffects.chosen(sheet, cid)})
		out.append({"ref": ref, "name": names.call("feature", ref), "text": text, "choice": o["choice"], "group": o["group"],
			"owner": o["owner"], "class": o["class"], "copy": o.get("copy", 1), "sub": sub})
	return out


static func _swaps(sheet: Dictionary, rs: RuleSet, levels_map: Dictionary) -> Dictionary:
	var out := {}
	var have: Dictionary = sheet.get("swaps", {}) if sheet.get("swaps") is Dictionary else {}
	for c: Variant in levels_map:
		var cls := str(c)
		if rs.cast_of(cls).is_empty():
			continue
		var row := {}
		for what: String in ["spells", "cantrips"]:
			var mode := rs.swap_mode(cls, what)
			var left := 0
			match mode:
				"long_rest_any":
					left = -1
				"never":
					left = 0
				_:
					left = Store.i(_dict(have.get(cls)).get(what, 0))
			row[what] = {"mode": mode, "left": left}
		out[cls] = row
	return out


## Open choice points: effect choices with fewer chosen values than n, plus lineage, size, background ASI (2024), subclass
## and ASI/feat slots. A choice gained at a character level ≤ sheet.legacy_until is flagged legacy (1.6).
## -> {open: [open choice points], all: [{id, kind, n, from, level, max}] of every effect choice (for validation)}
static func _choices(doc: Dictionary, rs: RuleSet, col: Dictionary, ns: Dictionary, levels_map: Dictionary, names: Callable,
		pr: Dictionary = {}, d: Dictionary = {}) -> Dictionary:
	var sheet := sheet_of(doc)
	var legacy := Store.i(sheet.get("legacy_until", 0))
	var out: Array = []
	var all: Array = []
	var ctx := CharValidate.option_context(doc, rs, d, _arr(col.get("options")), levels_map)
	for cp: Dictionary in col["choices"]:
		if bool(cp.get("preset", false)):
			continue
		var n := RuleEffects.value(cp.get("n", 1), ns)
		var have := RuleEffects.chosen(sheet, str(cp["id"])).size()
		var from := RuleEffects.choice_from(cp, sheet, rs)
		if str(cp["kind"]) == "expertise" and pr.get("expertise_from") is Array:
			# only skills (and tools) the character is proficient in
			var trained: Array = pr["expertise_from"]
			from = from.filter(func(x: Variant) -> bool: return str(x) in trained)
		var blocked: Array = []
		if str(cp["kind"]) == "feature":
			# option lists: only options whose prerequisites hold and that are not taken elsewhere (unless repeatable)
			var ok_from: Array = []
			for v: Variant in from:
				var oa := CharValidate.option_allowed(ctx, str(v), cp)
				if bool(oa["ok"]):
					ok_from.append(v)
				else:
					blocked.append({"value": str(v), "reason": oa["reason"], "text": oa["text"]})
			from = ok_from
		# the display name of the owner (feature, feat, class …) in the UI language: also for filled choices (pages show them)
		var lbl := ""
		var src := str(cp.get("src", ""))
		if src.begins_with("feature:"):
			lbl = names.call("feature", src.substr(8))
		elif src.begins_with("feat:"):
			lbl = names.call("feat", src.substr(5))
		else:
			lbl = _owner_name(str(cp.get("owner", "")), rs, names)
		var row := {"id": cp["id"], "kind": cp["kind"], "n": n, "from": from, "level": int(cp["level"]), "max": cp.get("max", null),
			"same": bool(cp.get("same", false)), "class": str(cp.get("class", "")), "blocked": blocked, "label": lbl}
		for k: String in ["group", "replace", "known"]:
			if cp.has(k):
				row[k] = cp[k]
		all.append(row)
		if have >= n or n <= 0:
			continue
		var orow := {"id": cp["id"], "kind": cp["kind"], "n": n, "have": have, "from": from,
			"label": lbl, "level": int(cp["level"]), "legacy": int(cp["level"]) <= legacy, "owner": cp.get("owner", ""), "blocked": blocked}
		if cp.has("known"):
			orow["known"] = cp["known"]
		out.append(orow)
	var sp := _dict(sheet.get("species"))
	var sp_ref := str(sp.get("ref", ""))
	var sd := rs.species(sp_ref)
	if not sd.is_empty():
		var lins := rs.lineages_of(sp_ref)
		if not lins.is_empty() and rs.lineage(str(sp.get("lineage", "")), sp_ref).is_empty():
			out.append({"id": "species:%s:lineage" % sp_ref, "kind": "lineage", "n": 1, "have": 0, "from": Array(lins),
				"label": names.call("species", sp_ref), "level": 1, "legacy": 1 <= legacy, "owner": "species:" + sp_ref})
		var sizes: Variant = sd.get("size", [])
		if sizes is Array and (sizes as Array).size() > 1 and str(sp.get("size", "")).is_empty():
			out.append({"id": "species:%s:size" % sp_ref, "kind": "size", "n": 1, "have": 0, "from": sizes,
				"label": names.call("species", sp_ref), "level": 1, "legacy": 1 <= legacy, "owner": "species:" + sp_ref})
	var bg := _dict(sheet.get("background"))
	var bd := rs.background(str(bg.get("ref", "")))
	if rs.edition == "2024" and not bd.is_empty() and not bool(sheet.get("abilities_final", false)) and _dict(bg.get("asi")).is_empty():
		out.append({"id": "background:asi", "kind": "background_asi", "n": 1, "have": 0, "from": _arr(bd.get("abilities")),
			"label": names.call("background", str(bg["ref"])), "level": 1, "legacy": 1 <= legacy, "owner": "background:" + str(bg["ref"])})
	var gain: Dictionary = RuleEffects.class_order(sheet)["gain"]
	for c: Variant in levels_map:
		var cls := str(c)
		var k := rs.klass(cls)
		var lv := int(levels_map[cls])
		var sl := Store.i(k.get("subclass_level", 3), 3)
		var subs: Dictionary = sheet.get("subclasses", {}) if sheet.get("subclasses") is Dictionary else {}
		if lv >= sl and str(subs.get(cls, "")).is_empty() and not rs.subclasses_of(cls).is_empty():
			var at := _gained(gain, cls, sl)
			out.append({"id": "%s:subclass" % cls, "kind": "subclass", "n": 1, "have": 0, "from": Array(rs.subclasses_of(cls)),
				"label": names.call("class", cls), "level": at, "legacy": at <= legacy, "owner": "class:" + cls})
		for al: int in asi_levels(rs, cls):
			if al > lv:
				continue
			if not asi_filled(sheet, cls, al):
				var at2 := _gained(gain, cls, al)
				var boon := al == Store.i(k.get("boon", 0))
				out.append({"id": "%s:%s:%d" % [cls, "boon" if boon else "asi", al], "kind": "boon" if boon else "asi_or_feat", "n": 1, "have": 0,
					"from": [], "label": names.call("class", cls), "level": at2, "legacy": at2 <= legacy, "owner": "class:" + cls, "class_level": al})
	return {"open": out, "all": all}


## ASI class levels of a class (classes.<c>.asi + the Epic Boon level).
static func asi_levels(rs: RuleSet, cls: String) -> Array[int]:
	var out: Array[int] = []
	var k := rs.klass(cls)
	for v: Variant in _arr(k.get("asi")):
		out.append(Store.i(v))
	var boon := Store.i(k.get("boon", 0))
	if boon > 0 and not (boon in out):
		out.append(boon)
	out.sort()
	return out


## An ASI slot (class, class level) is filled by an asi entry or a feat taken "level:<n>" for that class.
static func asi_filled(sheet: Dictionary, cls: String, class_level: int) -> bool:
	for a: Variant in _arr(sheet.get("asi")):
		if a is Dictionary and str((a as Dictionary).get("class", "")) == cls and Store.i((a as Dictionary).get("at", 0)) == class_level:
			return true
	for f: Variant in _arr(sheet.get("feats")):
		if f is Dictionary and str((f as Dictionary).get("from", "")) == "level:%d" % class_level:
			var fc := str((f as Dictionary).get("class", ""))
			if fc == cls or fc.is_empty():
				return true
	return false


static func _gained(gain: Dictionary, cls: String, cl: int) -> int:
	var g: Variant = gain.get(cls, [])
	if g is Array and cl >= 1 and cl <= (g as Array).size():
		return int(g[cl - 1])
	return 1


static func _owner_name(owner: String, rs: RuleSet, names: Callable) -> String:
	if owner == "languages":
		return I18n.t("Languages")              # the starting languages (no rules row to name them)
	if not owner.contains(":"):
		return ""
	var kind := owner.get_slice(":", 0)
	var slug := owner.get_slice(":", 1)
	match kind:
		"class", "subclass", "species", "lineage", "background", "feat":
			return names.call(kind, slug)
	return rs.name_of("feature", slug) if not slug.is_empty() else ""


## Display-name callable: ctx.names(kind, slug) first, the rules data otherwise.
static func _namer(rs: RuleSet, ctx: Dictionary) -> Callable:
	var ext: Callable = ctx.get("names", Callable()) if ctx.get("names") is Callable else Callable()
	return func(kind: String, slug: String) -> String:
		if slug.is_empty():
			return ""
		if ext.is_valid():
			var n := str(ext.call(kind, slug))
			if not n.is_empty():
				return n
		return rs.name_of(kind, slug)


# ================================================================ rule values of override keys

## The computed (rule) value of an override key (1.4) in a Derived; null when the derive has none.
static func rule_value(derived: Dictionary, key: String) -> Variant:
	match key:
		"ac":
			return _dict(derived.get("ac")).get("value")
		"hp_max":
			return _dict(derived.get("hp_max")).get("value")
		"init":
			return _dict(derived.get("init")).get("bonus")
		"speed":
			return _dict(derived.get("speed")).get("walk")
		"passive_perception":
			return _dict(derived.get("passive")).get("perception")
		"spell_dc", "spell_attack", "darkvision_ft", "pb", "level", "size":
			return derived.get(key)
		"class_text", "subclass_text", "species_text", "background_text":
			return derived.get(key)
		"languages_text":
			return _dict(derived.get("profs")).get("languages_text")
	var parts := key.split(".")
	if parts.size() == 2:
		match parts[0]:
			"ability":
				return _dict(_dict(derived.get("abilities")).get(parts[1])).get("score")
			"save":
				return _dict(_dict(derived.get("saves")).get(parts[1])).get("bonus")
			"skill":
				return _dict(_dict(derived.get("skills")).get(parts[1])).get("bonus")
	return null


## Effective value of an override record against the current rule value r (offset: r + value − rule; pin: value).
static func override_effective(o: Dictionary, r: Variant) -> Variant:
	if str(o.get("mode", "pin")) == "offset" and (r is int or r is float) and (o.get("value") is int or o.get("value") is float) \
			and (o.get("rule") is int or o.get("rule") is float):
		return int(r) + int(o["value"]) - int(o["rule"])
	return o.get("value")


# ================================================================ helpers

## null for an empty text (the projection then leaves the flat key untouched).
static func _text_or_null(t: String) -> Variant:
	if t.is_empty():
		return null
	return t


static func _parts(bonus: Dictionary, target: String) -> Array:
	return bonus[target] if bonus.get(target) is Array else []


static func _sum(parts: Array) -> int:
	var t := 0
	for p: Variant in parts:
		t += int((p as Dictionary).get("v", 0))
	return t


static func _arr(v: Variant) -> Array:
	return v if v is Array else []


static func _dict(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}
