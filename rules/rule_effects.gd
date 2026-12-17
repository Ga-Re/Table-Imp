class_name RuleEffects
extends RefCounted
## Effect interpreter (design 2.5): collects every active effect of a character (class and subclass features, species,
## lineage and traits, background, feats, chosen options, ASIs, active magic items) with the choice points they open,
## evaluates value specs over the PRE-DERIVE namespace and checks `when` gates. Pure and static.
##
## An effect record: {e: effect, src: "feature:second-wind" | "species:dwarf" | "feat:alert" | "item:<uid>" …,
##   owner: "class:fighter" …, level: character level when gained, class: class context, plus: +N of the carrying item,
##   item: uid of the carrying item ("" otherwise)}.
## A choice point: {id, kind, n (value spec), from (list id | Array), owner, src, level, preset: bool}.
##
## Items: an item's effects apply only while it is ACTIVE: equipped and, when the item needs attunement, attuned (1.3).
## Curated items take their effects from the rules package (magic_items.<slug>.effects); `effects` stored on an item are
## used only for items without curated data (free/homebrew items).

const MAX_DEPTH := 4


## Value of a spec: number | "@ref" | {ref, mul, div, add, min, max}. ns: the pre-derive namespace
## ({"pb", "level", "caster_level", "plus", "mod.<a>", "score.<a>", "class.<slug>"} plus "_rs"/"_levels" for @class_col).
static func value(spec: Variant, ns: Dictionary) -> int:
	if spec is int or spec is float:
		return int(spec)
	if spec is String:
		return _ref(spec, ns)
	if spec is Dictionary:
		var o: Dictionary = spec
		var base := float(value(o.get("ref", 0), ns))
		var mul := float(o.get("mul", 1)) if o.get("mul") != null else 1.0
		var div := float(o.get("div", 1)) if o.get("div") != null else 1.0
		if div == 0.0:
			div = 1.0
		var v := floori(base * mul / div) + (int(o.get("add", 0)) if o.get("add") != null else 0)
		if o.get("min") != null:
			v = maxi(v, int(o["min"]))
		if o.get("max") != null:
			v = mini(v, int(o["max"]))
		return v
	return 0


static func _ref(r: String, ns: Dictionary) -> int:
	var key := r.trim_prefix("@")
	if ns.has(key):
		return int(ns[key])
	if key.begins_with("class."):
		var lv: Variant = (ns.get("_levels", {}) as Dictionary).get(key.substr(6), 0) if ns.get("_levels") is Dictionary else 0
		return int(lv)
	if key.begins_with("class_col."):
		var parts := key.split(".")
		var rs: RuleSet = ns.get("_rs") as RuleSet
		if parts.size() == 3 and rs != null:
			var levels: Dictionary = ns.get("_levels", {}) if ns.get("_levels") is Dictionary else {}
			return rs.class_col(parts[1], parts[2], int(levels.get(parts[1], 0)))
	return 0


## True when every gate of `when` holds. st: {armor, shield, heavy, this_worn, ranged, melee, one_handed_melee, attuned}.
## Gates that depend on an attack (ranged, melee, one_handed_melee) are false outside an attack context.
static func gates_ok(when: Variant, st: Dictionary) -> bool:
	if not (when is Array):
		return true
	for g: Variant in when:
		match str(g):
			"armor":
				if not bool(st.get("armor", false)):
					return false
			"no_armor":
				if bool(st.get("armor", false)):
					return false
			"shield":
				if not bool(st.get("shield", false)):
					return false
			"no_shield":
				if bool(st.get("shield", false)):
					return false
			"no_heavy_armor":
				if bool(st.get("heavy", false)):
					return false
			"this_worn", "attuned":
				if not bool(st.get(str(g), true)):
					return false
			"ranged", "melee", "one_handed_melee":
				if not bool(st.get(str(g), false)):
					return false
			_:
				return false
	return true


## True when an effect depends on an attack (it is applied per attack row, not to the sheet totals).
static func attack_gated(when: Variant) -> bool:
	if not (when is Array):
		return false
	for g: Variant in when:
		if str(g) in ["ranged", "melee", "one_handed_melee"]:
			return true
	return false


## Rules data of an item ({} for free items): magic items by magic_item:<slug>, mundane ones by item:<slug>.
static func item_data(item: Dictionary, rs: RuleSet) -> Dictionary:
	if rs == null:
		return {}
	var ref := str(item.get("ref", ""))
	if ref.begins_with("magic_item:"):
		return rs.magic_item(ref.substr(11))
	if ref.begins_with("item:"):
		return rs.item_row(ref.substr(5))
	return {}


## {active, why ("" | "not_equipped" | "not_attuned"), needs_attune, curated, effects_from: rules|own|none}.
static func item_state(item: Dictionary, rs: RuleSet) -> Dictionary:
	var d := item_data(item, rs)
	var needs := bool(d.get("attune", false))
	var curated := str(item.get("ref", "")).begins_with("magic_item:") and not d.is_empty()
	var own: Array = item.get("effects", []) if item.get("effects") is Array else []
	var from := "none"
	if curated and d.get("effects") is Array and not (d["effects"] as Array).is_empty():
		from = "rules"
	elif not curated and not own.is_empty():
		from = "own"
	var why := ""
	if not bool(item.get("equipped", false)):
		why = "not_equipped"
	elif needs and not bool(item.get("attuned", false)):
		why = "not_attuned"
	return {"active": why.is_empty(), "why": why, "needs_attune": needs, "curated": curated, "effects_from": from}


## The effects of an item (curated data first; own effects only without curated data).
static func item_effects(item: Dictionary, rs: RuleSet) -> Array:
	var st := item_state(item, rs)
	match str(st["effects_from"]):
		"rules":
			return item_data(item, rs)["effects"]
		"own":
			return item["effects"]
	return []


## Values chosen for a choice point: a feat entry's own choices, background feat args (preset), else sheet.choices.
static func chosen(sheet: Dictionary, id: String, preset: Dictionary = {}) -> Array:
	if preset.has(id):
		var p: Variant = preset[id]
		return p if p is Array else [p]
	var ch: Variant = sheet.get("choices", {})
	if ch is Dictionary and (ch as Dictionary).has(id):
		var v: Variant = ch[id]
		return v if v is Array else [v]
	return []


## The allowed values of a choice point: its from list, narrowed to the spells of the class chosen in list_from (and of
## spell_level) when the point has one (Magic Initiate: the spells of the chosen list).
static func choice_from(cp: Dictionary, sheet: Dictionary, rs: RuleSet) -> Array:
	if rs == null:
		return cp.get("from", []) if cp.get("from") is Array else []
	var lf := str(cp.get("list_from", ""))
	if not lf.is_empty():
		var lst := chosen(sheet, lf)
		if not lst.is_empty():
			var lid := "spells:%s" % str(lst[0])
			if cp.has("spell_level"):
				lid += ":%d" % Store.i(cp["spell_level"])
			return rs.list_values(lid)
	var from := rs.list_values(cp.get("from", []))
	if cp.has("spell_level") and str(cp.get("kind", "")) == "spell":
		var lv := Store.i(cp["spell_level"])
		from = from.filter(func(x: Variant) -> bool: return Store.i(rs.spell(str(x)).get("level", -1)) == lv)
	return from


## Ordered class list [[slug, level]] and, per class, the character level at which each class level was gained.
static func class_order(sheet: Dictionary) -> Dictionary:
	var order: Array = []
	var gain: Dictionary = {}
	var levels: Array = sheet.get("levels", []) if sheet.get("levels") is Array else []
	var i := 0
	for row: Variant in levels:
		i += 1
		if not (row is Dictionary):
			continue
		var c := str((row as Dictionary).get("class", ""))
		if c.is_empty():
			continue
		if not gain.has(c):
			gain[c] = []
			order.append(c)
		(gain[c] as Array).append(i)
	var out: Array = []
	for c: String in order:
		out.append([c, (gain[c] as Array).size()])
	return {"order": out, "gain": gain, "total": i}


## Every effect record and choice point of a character (helper data for CharCalc, CharValidate, CharBuild).
## -> {effects: [records], choices: [choice points], feats: [{ref, src, from, class, level, preset}], spells_extra: {class: [refs]}}
static func collect(doc: Dictionary, rs: RuleSet) -> Dictionary:
	var sheet: Dictionary = doc["sheet"] if doc.get("sheet") is Dictionary else {}
	var c := Collector.new()
	c.rs = rs
	c.sheet = sheet
	var co := class_order(sheet)
	c.gain = co["gain"]
	c.char_level = int(co["total"])
	if rs == null:
		return c.result()
	# --- classes, subclasses, multiclass gains
	var first := true
	for pair: Array in co["order"]:
		var cls := str(pair[0])
		var lv := int(pair[1])
		var k := rs.klass(cls)
		if k.is_empty():
			first = false
			continue
		var owner := "class:" + cls
		var g1 := c.gained(cls, 1)
		if first:
			for a: Variant in _list(k.get("saves")):
				c.add({"op": "prof", "kind": "save", "key": str(a)}, owner, owner, g1, cls)
			for kind: String in ["armor", "weapons", "tools"]:
				c.profs(k.get(kind), kind, "%s:%s" % [cls, kind], owner, g1, cls)
			c.profs(k.get("weapon_items"), "weapons", "%s:weapons" % cls, owner, g1, cls)
			c.tool_choice(k.get("tool_choice"), "%s:tools" % cls, owner, g1, cls)
			var sk: Variant = k.get("skills", {})
			if sk is Dictionary and Store.i((sk as Dictionary).get("n", 0)) > 0:
				c.choice({"id": "%s:skills" % cls, "kind": "skill", "n": (sk as Dictionary)["n"], "from": (sk as Dictionary).get("from", "skills")},
					owner, owner, g1, cls, 0)
		else:
			var mc: Variant = k.get("mc", {})
			var gain_d: Variant = (mc as Dictionary).get("gain", {}) if mc is Dictionary else {}
			if gain_d is Dictionary:
				var gd: Dictionary = gain_d
				for kind: String in ["armor", "weapons", "tools", "skills"]:
					c.profs(gd.get(kind), kind, "mc:%s:%s" % [cls, kind], owner, g1, cls)
				for e: Variant in _list(gd.get("choose")):
					if e is Dictionary:
						c.choice(e, owner, owner, g1, cls, 0)
				for e: Variant in _list(gd.get("effects")):
					c.effect(e, owner, owner, g1, cls, 0)
		for e: Variant in _list(k.get("effects")):
			c.effect(e, owner, owner, g1, cls, 0)
		for row_l in range(1, lv + 1):
			for fid: Variant in _list(rs.class_row(cls, row_l).get("f")):
				c.feature(str(fid), owner, c.gained(cls, row_l), cls, row_l)
		var sub := str((sheet.get("subclasses", {}) as Dictionary).get(cls, "")) if sheet.get("subclasses") is Dictionary else ""
		var sd := rs.subclass(sub)
		if not sd.is_empty() and str(sd.get("class", "")) == cls:
			var sowner := "subclass:" + sub
			for e: Variant in _list(sd.get("effects")):
				c.effect(e, sowner, sowner, c.gained(cls, int(rs.klass(cls).get("subclass_level", 3))), cls, 0)
			var fs: Variant = sd.get("features", {})
			if fs is Dictionary:
				for key: Variant in fs:
					var fl := Store.i(key)
					if fl <= lv:
						for fid: Variant in _list(fs[key]):
							c.feature(str(fid), sowner, c.gained(cls, fl), cls, fl)
			c.sub_spells(sd.get("spells"), sowner, cls, lv)
			if sd.get("spells_by_land") is Dictionary and not str(sd.get("choice", "")).is_empty():
				var cid := "%s:%s" % [sub, str(sd["choice"])]
				c.choice({"id": cid, "kind": "land", "n": 1, "from": (sd["spells_by_land"] as Dictionary).keys()}, sowner, sowner,
					c.gained(cls, int(rs.klass(cls).get("subclass_level", 3))), cls, 0)
				var land := chosen(sheet, cid)
				if not land.is_empty():
					c.sub_spells((sd["spells_by_land"] as Dictionary).get(str(land[0])), sowner, cls, lv)
		first = false
	# --- species, lineage, traits (identical effects listed twice are applied once)
	var sp: Dictionary = sheet.get("species", {}) if sheet.get("species") is Dictionary else {}
	var sp_ref := str(sp.get("ref", ""))
	var sd2 := rs.species(sp_ref)
	if not sd2.is_empty():
		var owner := "species:" + sp_ref
		var seen := {}
		var groups: Array = [[sd2, owner]]
		var lin := str(sp.get("lineage", ""))
		if not lin.is_empty() and not rs.lineage(lin, sp_ref).is_empty():
			groups.append([rs.lineage(lin, sp_ref), "lineage:" + lin])
		for grp: Array in groups:
			var src := str(grp[1])
			for e: Variant in _list((grp[0] as Dictionary).get("effects")):
				var key := JSON.stringify(e)
				if not seen.has(key):
					seen[key] = true
					c.effect(e, src, owner, 1, "", 0)
			for t: Variant in _list((grp[0] as Dictionary).get("traits")):
				for e: Variant in _list(rs.feature(str(t)).get("effects")):
					var key2 := JSON.stringify(e)
					if not seen.has(key2):
						seen[key2] = true
						c.effect(e, "feature:" + str(t), owner, 1, "", 0)
	# --- background
	var bg: Dictionary = sheet.get("background", {}) if sheet.get("background") is Dictionary else {}
	var bg_ref := str(bg.get("ref", ""))
	var bd := rs.background(bg_ref)
	if not bd.is_empty():
		var owner := "background:" + bg_ref
		for kind: String in ["skills", "tools", "armor", "weapons"]:
			c.profs(bd.get(kind), kind, "%s:%s" % [owner, kind.trim_suffix("s")], owner, 1, "")
		c.profs(bd.get("weapon_items"), "weapons", owner + ":weapon", owner, 1, "")
		c.tool_choice(bd.get("tool_choice"), owner + ":tool", owner, 1, "")
		for e: Variant in _list(bd.get("effects")):
			c.effect(e, owner, owner, 1, "", 0)
		var of := rs.adapter.origin_feat(doc, rs)
		if not of.is_empty():
			var fargs: Variant = (bd.get("feat", {}) as Dictionary).get("args", {}) if bd.get("feat") is Dictionary else {}
			c.feat(of, "background", {"args": fargs if fargs is Dictionary else {}}, 1, "", 0)
	# --- languages (2024: Common + 2; 2014: species + background)
	var langs := rs.adapter.starting_languages(doc, rs)
	for l: Variant in _list(langs.get("fixed")):
		c.add({"op": "prof", "kind": "language", "key": str(l)}, "languages", "languages", 1, "")
	if not sp_ref.is_empty() or not bg_ref.is_empty() or rs.edition == "2024":
		for s: Variant in _list(langs.get("sources")):
			if s is Dictionary:
				c.choice({"id": str(s["id"]), "kind": "language", "n": s["n"], "from": s.get("from", "languages")}, "languages", "languages", 1, "", 0)
	# --- feats taken (ASI levels, manual, species …)
	for f: Variant in _list(sheet.get("feats")):
		if f is Dictionary:
			var fd: Dictionary = f
			var fl := _feat_level(fd, c)
			c.feat(str(fd.get("ref", "")), str(fd.get("from", "manual")), fd, fl, str(fd.get("class", "")), 0)
	# --- ability score improvements taken instead of a feat
	for a: Variant in _list(sheet.get("asi")):
		if a is Dictionary and (a as Dictionary).get("inc") is Dictionary:
			var ad: Dictionary = a
			var cls := str(ad.get("class", ""))
			c.add({"op": "asi", "inc": ad["inc"]}, "asi:%s:%d" % [cls, Store.i(ad.get("at", 0))], "class:" + cls,
				c.gained(cls, Store.i(ad.get("at", 0))), cls)
	# --- active items
	for it: Variant in _list(sheet.get("items")):
		if not (it is Dictionary):
			continue
		var item: Dictionary = it
		if not bool(item_state(item, rs)["active"]):
			continue
		for e: Variant in item_effects(item, rs):
			if e is Dictionary:
				c.add(e, "item:" + str(item.get("uid", "")), "item:" + str(item.get("uid", "")), c.char_level, "",
					Store.i(item.get("plus", 0)), str(item.get("uid", "")))
	return c.result()


## Character level at which a feat entry was taken ("level:4" + class → that class level; else 1).
static func _feat_level(fd: Dictionary, c: Collector) -> int:
	var from := str(fd.get("from", ""))
	if from.begins_with("level:"):
		var cls := str(fd.get("class", ""))
		var cl := from.substr(6).to_int()
		return c.gained(cls, cl) if not cls.is_empty() else cl
	return 1


static func _list(v: Variant) -> Array:
	return v if v is Array else []


## Accumulates effect records and choice points for collect().
class Collector extends RefCounted:
	var rs: RuleSet
	var sheet: Dictionary = {}
	var gain: Dictionary = {}
	var char_level := 0
	var effects: Array = []
	var choices: Array = []
	var feats: Array = []
	var spells_extra: Dictionary = {}
	var _choice_ids: Dictionary = {}
	var _features_seen: Dictionary = {}

	func result() -> Dictionary:
		return {"effects": effects, "choices": choices, "feats": feats, "spells_extra": spells_extra}

	## Character level at which `cls` reached class level `cl` (1 when unknown).
	func gained(cls: String, cl: int) -> int:
		var g: Variant = gain.get(cls, [])
		if g is Array and cl >= 1 and cl <= (g as Array).size():
			return int(g[cl - 1])
		return maxi(1, char_level)

	func add(e: Dictionary, src: String, owner: String, level: int, cls: String, plus: int = 0, item: String = "") -> void:
		effects.append({"e": e, "src": src, "owner": owner, "level": level, "class": cls, "plus": plus, "item": item})

	## Fixed proficiencies (Array of keys) or a choice ({n, from} → choice point id).
	func profs(v: Variant, kind: String, choice_id: String, owner: String, level: int, cls: String) -> void:
		var pk: String = {"armor": "armor", "weapons": "weapon", "tools": "tool", "skills": "skill", "languages": "language"}.get(kind, kind)
		if v is Array:
			for key: Variant in v:
				if key is Dictionary:
					effect(key, owner, owner, level, cls, 0)
				else:
					add({"op": "prof", "kind": pk, "key": str(key)}, owner, owner, level, cls)
		elif v is Dictionary and (v as Dictionary).has("n"):
			choice({"id": choice_id, "kind": pk, "n": v["n"], "from": (v as Dictionary).get("from", [])}, owner, owner, level, cls, 0)

	## A tool choice of a class or background ({id, n, from}).
	func tool_choice(v: Variant, default_id: String, owner: String, level: int, cls: String) -> void:
		if not (v is Dictionary) or Store.i((v as Dictionary).get("n", 0)) <= 0:
			return
		choice({"id": str((v as Dictionary).get("id", default_id)), "kind": "tool", "n": v["n"], "from": (v as Dictionary).get("from", "tools")},
			owner, owner, level, cls, 0)

	## A class/subclass feature; a feature that a class table lists at several levels (Action Surge at 2 and 17) counts once –
	## its uses come from value specs, its level-gated parts from their own `level`.
	func feature(fid: String, owner: String, level: int, cls: String, class_level: int) -> void:
		var key := owner + "|" + fid
		if _features_seen.has(key):
			return
		_features_seen[key] = true
		var f := rs.feature(fid)
		for e: Variant in RuleEffects._list(f.get("effects")):
			effect(e, "feature:" + fid, owner, level, cls, class_level)

	## Always-prepared subclass spells {"3": [refs]} up to the class level.
	func sub_spells(v: Variant, owner: String, cls: String, lv: int) -> void:
		if not (v is Dictionary):
			return
		for key: Variant in v:
			if Store.i(key) <= lv:
				for ref: Variant in RuleEffects._list(v[key]):
					add({"op": "spell", "ref": str(ref), "always": true}, owner, owner, gained(cls, Store.i(key)), cls)

	## One effect (a choose opens a choice point; chosen values become effects).
	func effect(e: Variant, src: String, owner: String, level: int, cls: String, class_level: int, depth: int = 0) -> void:
		if not (e is Dictionary):
			return
		var ef: Dictionary = e
		var op := str(ef.get("op", ""))
		if ef.has("level") and op in ["choose", "asi", "mastery", "resource"]:
			# a level-gated part of a feature: the owner's class level (character level outside classes)
			var have := (gain.get(cls, []) as Array).size() if not cls.is_empty() and gain.get(cls) is Array else char_level
			if have < Store.i(ef["level"]):
				return
		match op:
			"choose":
				choice(ef, src, owner, level, cls, depth)
			"asi":
				if ef.get("choose") is Dictionary:
					var ch: Dictionary = ef["choose"]
					var cid := str(ch.get("id", ef.get("id", "%s:asi" % src)))
					var cp := {"id": cid, "kind": "asi", "n": ch.get("n", 1), "from": ch.get("from", RulesSchema.ABILITIES), "max": ch.get("max", null),
						"same": bool(ch.get("same", false))}
					_add_choice(cp, src, owner, level, cls)
					for v: Variant in RuleEffects.chosen(sheet, cid, _preset):
						var inc := {str(v): Store.i(ch.get("each", 1), 1)}
						add({"op": "asi", "inc": inc, "cap": ch.get("max", ef.get("cap", null))}, src, owner, level, cls)
					if ef.has("inc"):
						add({"op": "asi", "inc": ef["inc"], "cap": ef.get("cap", null)}, src, owner, level, cls)
				else:
					add(ef, src, owner, level, cls)
			"mastery":
				var mid := str(ef.get("id", "%s:mastery" % owner.trim_prefix("class:")))
				_add_choice({"id": mid, "kind": "mastery", "n": ef.get("n", 0), "from": ef.get("from", "mastery_weapons")}, src, owner, level, cls)
				for v2: Variant in RuleEffects.chosen(sheet, mid, _preset):
					add({"op": "_mastery", "key": str(v2)}, src, owner, level, cls)
			_:
				add(ef, src, owner, level, cls)

	var _preset: Dictionary = {}

	func choice(ef: Dictionary, src: String, owner: String, level: int, cls: String, depth: int) -> void:
		var id := str(ef.get("id", ""))
		if id.is_empty():
			return
		_add_choice(ef, src, owner, level, cls)
		var kind := str(ef.get("kind", ""))
		for v: Variant in RuleEffects.chosen(sheet, id, _preset):
			var key := str(v)
			match kind:
				"skill", "save", "armor", "weapon", "tool", "language":
					add({"op": "prof", "kind": kind, "key": key}, "choice:" + id, owner, level, cls)
				"expertise":
					add({"op": "expertise", "key": key}, "choice:" + id, owner, level, cls)
				"spell":
					add({"op": "spell", "ref": key, "always": true, "ability": _spell_ability(ef, id), "uses": ef.get("uses", null)},
						"choice:" + id, owner, level, cls)
				"asi", "ability_inc":
					add({"op": "asi", "inc": {key: 1}, "cap": ef.get("max", null)}, "choice:" + id, owner, level, cls)
				"mastery":
					add({"op": "_mastery", "key": key}, "choice:" + id, owner, level, cls)
				"feat":
					if depth < RuleEffects.MAX_DEPTH:
						feat(key, "choice:" + id, {}, level, cls, depth + 1)
				"feature":
					if depth < RuleEffects.MAX_DEPTH:
						for e: Variant in RuleEffects._list(rs.feature(key).get("effects")):
							effect(e, "feature:" + key, owner, level, cls, 0, depth + 1)

	## Spellcasting ability of spells from a choice: the entry's own `ability` (an ability or "choice:<id>", resolved here so
	## a feat's preset counts too), else the sibling ability choice "<prefix>:ability" (Magic Initiate). "" = none.
	func _spell_ability(ef: Dictionary, id: String) -> String:
		var ab := str(ef.get("ability", ""))
		var cid := ""
		if ab.begins_with("choice:"):
			cid = ab.substr(7)
		elif ab.is_empty() and id.contains(":"):
			cid = id.substr(0, id.rfind(":")) + ":ability"
		if not cid.is_empty():
			var ch := RuleEffects.chosen(sheet, cid, _preset)
			ab = str(ch[0]) if not ch.is_empty() else ""
		return ab if ab in RulesSchema.ABILITIES else ""

	func _add_choice(ef: Dictionary, src: String, owner: String, level: int, cls: String) -> void:
		var id := str(ef.get("id", ""))
		if _choice_ids.has(id):
			return
		_choice_ids[id] = true
		var cp := {"id": id, "kind": str(ef.get("kind", "")), "n": ef.get("n", 1), "from": ef.get("from", []), "owner": owner,
			"src": src, "level": level, "class": cls, "preset": _preset.has(id)}
		for k: String in ["max", "same", "list_from", "spell_level"]:
			if ef.has(k):
				cp[k] = ef[k]
		choices.append(cp)

	## A feat and its effects. entry: the sheet.feats entry ({choices}) or {args} for a background feat.
	func feat(ref: String, from: String, entry: Dictionary, level: int, cls: String, depth: int) -> void:
		if ref.is_empty():
			return
		var fd := rs.feat(ref)
		feats.append({"ref": ref, "src": from, "from": from, "class": cls, "level": level, "known": not fd.is_empty()})
		if fd.is_empty():
			return
		var saved := _preset
		var preset := {}
		var args: Variant = entry.get("args", {})
		if args is Dictionary:
			for e: Variant in RuleEffects._list(fd.get("effects")):
				if e is Dictionary and str((e as Dictionary).get("op", "")) == "choose":
					var cid := str((e as Dictionary).get("id", ""))
					for k: Variant in args:
						if cid.ends_with(":" + str(k)):
							preset[cid] = [args[k]] if not (args[k] is Array) else args[k]
		if entry.get("choices") is Dictionary:
			for k2: Variant in entry["choices"]:
				preset[str(k2)] = entry["choices"][k2]
		_preset = preset
		for e: Variant in RuleEffects._list(fd.get("effects")):
			effect(e, "feat:" + ref, "feat:" + ref, level, cls, 0, depth)
		_preset = saved
