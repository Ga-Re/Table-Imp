class_name AtlasMeet
extends RefCounted
## Encounters on a journey: the ones the GM has prepared, and the generator (friendly, neutral, hostile).
##
## Prepared, in atlas.json: encounters: [{id, title, mood (MOODS), text, where ("" = anywhere, "route" = on roads and ships,
##   "open" = outside of all regions, or a region id), scene_id (own scene, "" = made when it happens), result (what the
##   generator made, {} = written by hand), repeat, used (how often it happened)}]
## A result is what a day of a journey holds (AtlasTrip): the keys of EncounterGen.roll_table() plus
##   {title, mood, source "prepared" | "generator" | "table", prepared_id, npc (GenEngine "npc" result)}.
## The generator takes its texts from assets/data/generators/travel.json, people from GenEngine, enemies from the bestiary by terrain.

const MOODS := [["friendly", "Friendly##encounter", "users"], ["neutral", "Open##encounter", "footprints"], ["hostile", "Hostile##encounter", "swords"]]


static func blank() -> Dictionary:
	return {"title": "", "mood": "friendly", "text": "", "where": "", "scene_id": "", "result": {}, "repeat": false, "used": 0}


static func clean(d: Dictionary) -> void:
	var out: Array = []
	for e: Variant in (d["encounters"] if d["encounters"] is Array else []):
		if e is Dictionary and not str((e as Dictionary).get("id", "")).is_empty():
			Model.fill(e, blank())
			if not (e["result"] is Dictionary):
				e["result"] = {}
			if mood_index(str(e["mood"])) < 0:
				e["mood"] = "neutral"
			out.append(e)
	d["encounters"] = out


static func mood_index(mood: String) -> int:
	for i in MOODS.size():
		if str(MOODS[i][0]) == mood:
			return i
	return -1


static func mood_label(mood: String) -> String:
	return I18n.t(str(MOODS[maxi(0, mood_index(mood))][1]))


static func mood_icon(mood: String) -> String:
	return str(MOODS[maxi(0, mood_index(mood))][2])


static func mood_color(mood: String) -> Color:
	return {"friendly": AppTheme.SUCCESS, "hostile": AppTheme.WARNING}.get(mood, AppTheme.INFO)

# ================================================================ prepared

static func list(cid: String) -> Array:
	return Atlas.state(cid)["encounters"]


static func get_one(cid: String, id: String) -> Dictionary:
	for e: Dictionary in list(cid):
		if str(e["id"]) == id:
			return e
	return {}


## Keep an encounter for a journey. fields: keys of blank().
static func prepare(cid: String, fields: Dictionary = {}) -> Dictionary:
	var e := blank()
	e.merge(fields, true)
	e["id"] = Store.new_id()
	if str(e["title"]).strip_edges().is_empty():
		e["title"] = I18n.t("New encounter")
	list(cid).append(e)
	Atlas.save(cid)
	return e


## The same from a generator result.
static func prepare_result(cid: String, result: Dictionary) -> Dictionary:
	return prepare(cid, {"title": title_of(result), "mood": str(result.get("mood", "neutral")), "text": str(result.get("text", "")), "result": result.duplicate(true)})


static func remove(cid: String, id: String) -> void:
	Atlas.state(cid)["encounters"] = list(cid).filter(func(e: Dictionary) -> bool: return str(e["id"]) != id)
	Atlas.save(cid)


## Prepared encounters that can happen here: the place fits, and it has not happened yet or may happen again.
static func fitting(cid: String, map_id: String, pos: Vector2) -> Array:
	var region := str(AtlasLand.region_at(cid, map_id, pos).get("id", ""))
	var on_route := not AtlasLand.route_near(cid, map_id, pos, AtlasLand.NEAR).is_empty()
	return list(cid).filter(func(e: Dictionary) -> bool:
		if Store.i(e["used"]) > 0 and not bool(e["repeat"]):
			return false
		match str(e["where"]):
			"": return true
			"route": return on_route
			"open": return region.is_empty()
		return str(e["where"]) == region)


static func as_result(e: Dictionary) -> Dictionary:
	var r := (e["result"] as Dictionary).duplicate(true)
	r.merge({"ok": true, "kind": "text", "groups": [], "xp": 0, "rating": "", "roll": 0, "die": 0})
	r.merge({"title": str(e["title"]), "mood": str(e["mood"]), "text": str(e["text"]), "source": "prepared", "prepared_id": str(e["id"])}, true)
	return r

# ================================================================ what could happen here

const GENERATOR := "-"                   # table_id: prepared encounters and the generator even when the world has a table


## A suggestion for a spot: the table of the land, else one of the prepared encounters, the table of the world or a new one.
## rule: the region or map.wild {table_id, friendly (% of peaceful ones)}. {} = its table was deleted.
static func suggest(cid: String, map_id: String, pos: Vector2, rule: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var table_id := str(rule.get("table_id", ""))
	if not table_id.is_empty() and table_id != GENERATOR:
		return from_table(cid, table_id, opts)
	var r := RandomNumberGenerator.new()
	if opts.has("seed"):
		r.seed = int(opts["seed"])
	else:
		r.randomize()
	var mine := fitting(cid, map_id, pos).filter(func(e: Dictionary) -> bool: return str(e["id"]) != str(opts.get("not", "")))
	if not mine.is_empty() and r.randf() < 0.7:
		return as_result(mine[r.randi_range(0, mine.size() - 1)])
	var town := AtlasTown.is_town_map(cid, map_id)       # the table of the world is about the open country
	var usual := WorldPrefs.table(WorldPrefs.world_for(cid), "meet") if table_id.is_empty() and not town else ""
	if not EncounterTables.get_table(usual).is_empty():
		return from_table(cid, usual, opts)
	var mood := "hostile" if r.randf() * 100.0 >= Store.f(rule.get("friendly", 60.0), 60.0) else ("friendly" if r.randf() < 0.65 else "neutral")
	var near := AtlasLand.route_near(cid, map_id, pos, AtlasLand.NEAR)
	return generate({"mood": mood, "terrain": str(rule.get("terrain", "")) if not town else "urban", "town": town, "night": bool(opts["night"]) if opts.has("night") else town and AtlasStroll.is_night(cid), "water": not near.is_empty() and AtlasLand.is_water(near["route"]),
		"levels": EncounterMath.party_levels(cid), "seed": r.randi()})


static func from_table(cid: String, table_id: String, opts: Dictionary = {}) -> Dictionary:
	var table := EncounterTables.get_table(table_id)
	if table.is_empty():
		return {}
	var o := {"levels": EncounterMath.party_levels(cid)}
	if opts.has("seed"):
		o["seed"] = opts["seed"]
	var out := EncounterGen.roll_table(table, o)
	out.erase("row")                         # the table itself is not kept in the log
	out["source"] = "table"
	out["table"] = str(table["name"])
	out["mood"] = "hostile" if str(out["kind"]) == "enemies" else "neutral"
	return out

# ================================================================ generator

## opts: mood ("" = any), terrain (EnemyDB key), water, town and night (inside a town), levels (party), seed, pool (enemies, tests).
static func generate(opts: Dictionary = {}) -> Dictionary:
	var r := RandomNumberGenerator.new()
	r.seed = int(opts["seed"]) if opts.has("seed") else randi()
	var mood := str(opts.get("mood", ""))
	if mood_index(mood) < 0:
		mood = str(MOODS[r.randi_range(0, 2)][0])
	var terrain := str(opts.get("terrain", ""))
	var town := bool(opts.get("town", false))
	var water := bool(opts.get("water", false)) and not town
	var fit: Array = []
	for e: Dictionary in GenEngine.data("travel").get("entries", []):
		if str(e["mood"]) != mood or bool(e.get("water", false)) != water or bool(e.get("town", false)) != town:
			continue
		if town and not str(e.get("time", "")).is_empty() and (str(e["time"]) == "night") != bool(opts.get("night", false)):
			continue
		var envs: Array = e.get("envs", [])
		if envs.is_empty() or envs.has(terrain):
			fit.append(e)
			if envs.has(terrain):            # what belongs to this land comes up more often
				fit.append(e)
	var out := {"ok": true, "kind": "text", "title": mood_label(mood), "mood": mood, "text": "", "groups": [], "xp": 0, "rating": "", "roll": 0, "die": 0, "source": "generator"}
	if fit.is_empty():
		return out
	var pick: Dictionary = fit[r.randi_range(0, fit.size() - 1)]
	var text := GenEngine.loc(pick["text"])
	var tag := str(pick.get("npc", ""))
	if not tag.is_empty():
		var npc := GenEngine.npc({"occupation_tag": tag}, r.randi())
		out["npc"] = npc
		text = text.replace("{npc}", GenEngine.field_text(npc, "name"))
		text += "\n\n**%s** – %s. %s %s." % [GenEngine.field_text(npc, "name"), GenEngine.field_text(npc, "species"), GenEngine.field_text(npc, "appearance"), GenEngine.field_text(npc, "personality")]
	text = text.replace("{place}", GenEngine.place_name(r.randi())).replace("{n}", str(r.randi_range(3, 9)))
	if text.contains("{rumour}"):
		text = text.replace("{rumour}", GenEngine.field_text(GenEngine.rumour({}, r.randi()), "rumour"))
	if not str(pick.get("shop", "")).is_empty():
		var shop := GenEngine.shop({"kind": str(pick["shop"]), "settlement": "village"}, r.randi())
		var stock: Array = GenEngine.get_field(shop, "stock").get("items", [])
		if not stock.is_empty():
			text += "\n\n**%s**\n\n- %s" % [I18n.t("Goods"), "\n- ".join(PackedStringArray(stock))]
	out["title"] = GenEngine.loc(pick["title"])
	out["text"] = text
	if mood == "hostile":
		_enemies(out, opts, terrain, r)
	return out


static func _enemies(out: Dictionary, opts: Dictionary, terrain: String, r: RandomNumberGenerator) -> void:
	var levels: Array = opts.get("levels", []) if opts.get("levels") is Array else []
	var o := {"difficulty": "low" if r.randf() < 0.6 else "moderate", "same_type": true, "max_kinds": 2, "seed": r.randi()}
	if levels.is_empty():
		o.merge({"party_level": 3, "party_size": 4})
	else:
		o["levels"] = levels
	if opts.has("pool"):
		o["pool"] = opts["pool"]
	var got := {}
	if not terrain.is_empty():
		o["envs"] = [terrain]
		got = EncounterGen.generate(o)
		o.erase("envs")                      # nobody in the bestiary is marked for this land: anybody
	if (got.get("groups", []) as Array).is_empty():
		got = EncounterGen.generate(o)
	var groups: Array = got.get("groups", [])
	if groups.is_empty():
		return
	out["kind"] = "enemies"
	out["groups"] = groups
	out["xp"] = EncounterGen.total_xp(groups)
	out["rating"] = EncounterGen.rate(int(out["xp"]), levels)

# ================================================================ texts

static func enemies_text(result: Dictionary) -> String:
	var names := PackedStringArray()
	for g: Variant in result.get("groups", []):
		if g is Dictionary:
			names.append("%d × %s" % [Store.i(g["count"]), g["name"]])
	return ", ".join(names)


static func title_of(result: Dictionary) -> String:
	var t := str(result.get("title", "")).strip_edges()
	var who := enemies_text(result)
	if t.is_empty():
		t = who if not who.is_empty() else (Markdown.summary(str(result.get("text", ""))) if not str(result.get("text", "")).is_empty() else I18n.t("Encounter"))
	return t if t.length() <= 80 else t.substr(0, 79) + "…"
