class_name SheetService
extends RefCounted
## Headless entry to character sheets (design 6.0) for the phone remote, NpcActions, print and SaveBonus: the derive of a
## character, actions that save at once, the formula namespace (4.3) and peek() – a derive that never migrates or saves.
##
## derived() and apply() go through SheetSession (the live session when a view has the character open, else a short-lived
## one), so migration (by path, design 7.0), foreign edits, released pins and the projection work exactly as in the sheet.
## apply() saves immediately (sheet.rev + 1). Caches are keyed by sheet.rev + the live state hash and cleared on workspace,
## language and rules package changes.

static var _cache: Dictionary = {}       # id -> {key, derived}
static var _peek: Dictionary = {}        # id -> {key, derived}


## The derive of a character (with "eff"), migrated and projected; {} when the id is unknown.
static func derived(character_id: String) -> Dictionary:
	var doc: Dictionary = Campaigns.get_character(character_id)
	if doc.is_empty():
		return {}
	var s := SheetSession.live(character_id)
	if s != null:
		s.refresh()
		return s.derived
	if SheetDoc.has_sheet(doc) and _cache.has(character_id):
		var c: Dictionary = _cache[character_id]
		if str(c["key"]) == SheetSession.cache_key(doc):
			return c["derived"]
	s = SheetSession.open(character_id)
	if s == null:
		return {}
	s.flush()
	_cache[character_id] = {"key": SheetSession.cache_key(s.doc), "derived": s.derived}
	return s.derived


## Runs a SheetActions / CharBuild action by name, projects and saves at once (rev + 1). -> the action result {ok, error, …}.
static func apply(character_id: String, action: String, args: Dictionary = {}) -> Dictionary:
	var s := SheetSession.open(character_id)
	if s == null:
		return {"ok": false, "error": I18n.t("Unknown character."), "errors": [], "changed": [], "result": {}}
	var r := s.act(action, args)
	s.flush()
	forget(character_id)
	return r


## Adds an item by name to a character (NpcActions.give_to): a rules or compendium item when the name matches, else a free one.
static func add_item_by_name(ch: Dictionary, name: String, qty: int = 1) -> Dictionary:
	return apply(str(ch.get("id", "")), "add_item_by_name", {"name": name, "qty": qty})


## Formula resolver over a derive + doc (template formulas, 4.3).
static func resolver(doc: Dictionary, d: Dictionary) -> Callable:
	return func(ref: String) -> Variant: return resolve(doc, d, ref, null)


## Derive WITHOUT migrating or saving (SaveBonus: Play saves equal the sheet's saves). {} for characters without a sheet of
## this version. Cached by rev + live state; the returned dict is shared – read it, do not change it.
static func peek(doc: Dictionary) -> Dictionary:
	if not SheetDoc.has_sheet(doc):
		return {}
	var id := str(doc.get("id", ""))
	var key := SheetSession.cache_key(doc)
	if not id.is_empty() and _peek.has(id) and str((_peek[id] as Dictionary)["key"]) == key:
		return (_peek[id] as Dictionary)["derived"]
	var sh: Dictionary = doc["sheet"]
	var rs := RuleSets.get_set(str(sh.get("rules", "")))
	var cid := CampaignUnits.campaign_of(id) if not id.is_empty() else ""
	var d := CharCalc.derive(doc, rs, {"house": {"hp_max": CampaignRules.is_on(cid, "hp_max_level")}, "extra_weight": CampaignMoney.weight(cid, doc)})
	SheetDoc.effective(d, doc)
	if not id.is_empty():
		_peek[id] = {"key": key, "derived": d}
	return d


## Drop the cached derive of one character ("" = all).
static func forget(character_id: String) -> void:
	if character_id.is_empty():
		clear_cache()
		return
	_cache.erase(character_id)
	_peek.erase(character_id)


static func clear_cache() -> void:
	_cache.clear()
	_peek.clear()

# ================================================================ formula namespace (4.3)

## One ref (without "@") over Derived + doc: float, bool, Array (items.weight, spells.prepared) or null (unknown).
## template serves calc.<key> (null: the character's template).
static func resolve(doc: Dictionary, d: Dictionary, ref: String, template: SheetTemplate) -> Variant:
	var r := ref.trim_prefix("@")
	var p := r.split(".")
	var head := p[0]
	var a := p[1] if p.size() > 1 else ""
	var eff: Dictionary = d.get("eff", {}) if d.get("eff") is Dictionary else {}
	var sh: Dictionary = doc.get("sheet", {}) if doc.get("sheet") is Dictionary else {}
	match head:
		"level":
			return _f(eff.get("level", d.get("level", doc.get("level", 0))))
		"pb":
			return _f(eff.get("pb", d.get("pb", 2)))
		"xp":
			return _f(sh.get("xp", 0))
		"helper":
			return bool(sh.get("helper", false)) and str(d.get("rules_state", "none")) == "ok"
		"inspiration":
			return bool(sh.get("inspiration", false))
		"exhaustion":
			return _f(SheetDoc.dig(d, ["exhaustion", "level"]))
		"ac":
			return _f(eff.get("ac", doc.get("ac")))
		"init":
			return _f(eff.get("init", doc.get("init_bonus")))
		"speed":
			if a.is_empty() or a == "walk":
				return _f(eff.get("speed", doc.get("speed")))
			return _f(SheetDoc.dig(d, ["speed", a]))
		"hp":
			match a:
				"":
					return _f(doc.get("hp", 0))
				"max":
					return _f(doc.get("hp_max", 0))
				"temp":
					return _f(doc.get("hp_temp", 0))
			return null
		"ability":
			return _f(eff.get("ability." + a, SheetDoc.dig(d, ["abilities", a, "score"])))
		"mod":
			var sc: Variant = eff.get("ability." + a, SheetDoc.dig(d, ["abilities", a, "score"]))
			if sc == null:
				return null
			return float(CharCalc.ability_mod(Store.i(sc, 10)))
		"save":
			return _f(eff.get("save." + a, SheetDoc.dig(d, ["saves", a, "bonus"])))
		"check":
			var c: Variant = SheetDoc.dig(d, ["checks", a])
			return _f(c) if c != null else null
		"skill":
			var slug := _slug(a)
			return _f(eff.get("skill." + slug, SheetDoc.dig(d, ["skills", slug, "bonus"])))
		"passive":
			var slug := _slug(a)
			if slug == "perception" and eff.has("passive_perception"):
				return _f(eff["passive_perception"])
			var pv: Variant = SheetDoc.dig(d, ["passive", slug])
			if pv != null:
				return _f(pv)
			var sb: Variant = eff.get("skill." + slug, SheetDoc.dig(d, ["skills", slug, "bonus"]))
			if sb == null:
				return null
			return 10.0 + float(Store.i(sb))
		"class":
			var lv := CharCalc.class_levels(doc)
			return float(Store.i(lv.get(_slug(a), lv.get(a, 0))))
		"class_col":
			if p.size() < 3:
				return null
			var rs := RuleSets.get_set(str(sh.get("rules", "")))
			if rs == null:
				return 0.0
			var cls := _slug(a)
			var lvl := Store.i(CharCalc.class_levels(doc).get(cls, 0))
			if lvl <= 0:
				return 0.0
			var v := rs.class_col(cls, p[2], lvl)
			if v == 0 and p[2].contains("_"):
				v = rs.class_col(cls, p[2].replace("_", "-"), lvl)
			return float(v)
		"caster_level":
			var rs2 := RuleSets.get_set(str(sh.get("rules", "")))
			if rs2 == null:
				return 0.0
			return float(Multiclass.caster_level(CharCalc.class_levels(doc), rs2, sh.get("subclasses", {}) if sh.get("subclasses") is Dictionary else {}))
		"spell":
			match a:
				"any":
					var casting: Array = d.get("spellcasting") if d.get("spellcasting") is Array else []
					var known: Array = d.get("spells") if d.get("spells") is Array else []
					return not casting.is_empty() or not known.is_empty()
				"dc":
					return _f(eff.get("spell_dc", d.get("spell_dc")))
				"attack":
					return _f(eff.get("spell_attack", d.get("spell_attack")))
			return null
		"slots":
			if p.size() < 3:
				return null
			for s: Variant in d.get("slots", []) if d.get("slots") is Array else []:
				if s is Dictionary and Store.i((s as Dictionary).get("level")) == a.to_int():
					return _f((s as Dictionary).get(p[2], 0))
			return 0.0
		"res":
			if p.size() < 3:
				return null
			var rid := _slug(a)
			for x: Variant in d.get("resources", []) if d.get("resources") is Array else []:
				if x is Dictionary and str((x as Dictionary).get("id", "")) in [rid, a]:
					return _f((x as Dictionary).get(p[2], 0))
			return 0.0
		"custom":
			var cv: Variant = (sh.get("custom", {}) as Dictionary).get(a) if sh.get("custom") is Dictionary else null
			if cv is bool:
				return cv
			if cv is int or cv is float:
				return float(cv)
			return null
		"calc":
			var t := template
			if t == null:
				t = SheetTemplates.get_template(SheetTemplates.fallback_for(doc))
			if t == null:
				return null
			var vals := t.eval_calc(func(x: String) -> Variant: return resolve(doc, d, x, t))
			return vals.get(a)
		"coins":
			var cid := CampaignUnits.campaign_of(str(doc.get("id", "")))
			var purses: Dictionary = doc.get("purses", {}) if doc.get("purses") is Dictionary else {}
			var purse: Dictionary = purses.get(cid, {}) if purses.get(cid) is Dictionary else {}
			return _f(purse.get(a, 0))
		"items":
			if a != "weight":
				return null
			var out: Array = []
			for it: Variant in sh.get("items", []) if sh.get("items") is Array else []:
				if it is Dictionary:
					out.append(Store.f((it as Dictionary).get("weight", 0.0)) * maxi(0, Store.i((it as Dictionary).get("qty", 1), 1)))
			return out
		"spells":
			if a != "prepared":
				return null
			var out2: Array = []
			for s2: Variant in d.get("spells", []) if d.get("spells") is Array else []:
				if s2 is Dictionary and str((s2 as Dictionary).get("state", "")) in ["prepared", "always"] and Store.i((s2 as Dictionary).get("level", 0)) > 0:
					out2.append(float(Store.i((s2 as Dictionary).get("level", 0))))
			return out2
	return null


## "sleight_of_hand" -> "sleight-of-hand" (formula refs use "_", rules slugs "-").
static func _slug(s: String) -> String:
	return s.replace("_", "-")


static func _f(v: Variant) -> Variant:
	if v is int or v is float:
		return float(v)
	if v is bool:
		return v
	return null
