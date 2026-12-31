class_name PlayFlowStart
extends RefCounted
## The FIRST start of a scene set up in the scene editor (Play._load_scene, first-start branch; static, works on the
## running map of the Play autoload):
##   place_party(record)    the party's tokens stand on the scene's start points ★1 … (scene.start_points) in the
##                          order of scene.party_order (the other characters follow); a star taken / missing → the
##                          nearest free cell next to the last star (not behind a move wall, inside the map). A scene
##                          without start points places nothing (Play.auto_place_pcs then uses the party marker as
##                          before).
##   prepare_figures(record) figures of groups hidden at the start (groups[].visible == false) are hidden; figures with
##                          `hp_roll` get rolled hit points (the stat block's hit dice), every level of the map.


## Tokens for the active characters that have none yet, on the start points (their level). Returns the new tokens.
static func place_party(rec: Dictionary) -> Array[Dictionary]:
	var added: Array[Dictionary] = []
	var sps: Array = (rec.get("start_points", []) as Array).filter(func(s: Variant) -> bool: return s is Dictionary) \
		if rec.get("start_points") is Array else []
	if sps.is_empty() or not Play.has_map():
		return added
	var doc := Play.active_map()
	var lids := MapLevels.ids(doc)
	var first := lids[0] if not lids.is_empty() else MapLevels.active_id(doc)
	var shown := MapLevels.active_id(doc)
	var have := {}
	var occupied := {}   # level id -> [positions]
	for e: Dictionary in MapLevels.all_tokens(doc):
		var t: Dictionary = e["token"]
		have[str(t.get("character_id", ""))] = true
		if not occupied.has(str(e["level"])):
			occupied[str(e["level"])] = []
		(occupied[str(e["level"])] as Array).append(Store.v2(t.get("pos")))
	var order: Array = rec.get("party_order", []) if rec.get("party_order") is Array else []
	var party := party_in_order(str(rec.get("campaign_id", "")), order)
	for i in party.size():
		var ch: Dictionary = party[i]
		if have.has(str(ch.get("id", ""))):
			continue
		var sp: Dictionary = sps[mini(i, sps.size() - 1)]
		var lid := str(sp.get("level", ""))
		if lid.is_empty() or not MapLevels.has(doc, lid):
			lid = first if MapLevels.has(doc, first) else shown
		var data := MapLevels.data_of(doc, lid)
		var grid: Dictionary = data.get("grid", doc.get("grid", {})) if data.get("grid") is Dictionary else doc.get("grid", {})
		var cell := maxf(8.0, MapGeo.grid_px(grid))
		var anchor := Store.v2(sp.get("pos"))
		var taken: Array = occupied.get(lid, [])
		var pos := anchor
		if i >= sps.size() or taken.any(func(p: Variant) -> bool: return MapGeo.ground_dist(p as Vector2, anchor, grid) < cell * 0.6):
			# like Play.place_party: the nearest free cell on this side of the walls (move walls of the star's level),
			# inside the map
			var segs := MapGeo.wall_segments(data.get("walls", []), "move", MapGeo.grid_px(grid))
			var blocked := func(a: Vector2, b: Vector2) -> bool: return not MapGeo.has_line_of_sight(a, b, segs)
			pos = Play.placement_positions(anchor, 1, grid, taken, blocked, _map_rect(doc, data, lid == shown))[0]
		var t := Play.token_from_character(ch)
		t["pos"] = Store.arr(pos)
		if lid == shown:
			Play.get_view().add_token(t)
		else:
			(data["tokens"] as Array).append(t)
		taken.append(pos)
		occupied[lid] = taken
		added.append(t)
		Play._link_combatant(t)
	if not added.is_empty():
		Play.mark_dirty()
	return added


## The map's rect of a level (the shown one: the live view's).
static func _map_rect(doc: Dictionary, data: Dictionary, shown: bool) -> Rect2:
	if shown and Play.get_view() != null:
		return Play.get_view().get_map_rect()
	var s := Store.v2(data.get("size", doc.get("size", [3000, 2000])), Vector2(3000, 2000))
	return Rect2(Vector2.ZERO, Vector2(maxf(16.0, s.x), maxf(16.0, s.y)))


## The campaign's active characters that are here tonight: first in `order` (character ids = start point order), then the rest.
static func party_in_order(campaign_id: String, order: Array) -> Array[Dictionary]:
	var chars := CampaignOps.present_of(campaign_id) if not campaign_id.is_empty() else []
	var by_id := {}
	for c: Variant in chars:
		if c is Dictionary:
			by_id[str((c as Dictionary).get("id", ""))] = c
	var out: Array[Dictionary] = []
	for cid: Variant in order:
		if by_id.has(str(cid)):
			out.append(by_id[str(cid)])
			by_id.erase(str(cid))
	for c: Variant in chars:
		if c is Dictionary and by_id.has(str((c as Dictionary).get("id", ""))):
			out.append(c)
	return out


## Hidden groups hide their figures; hp_roll figures roll their hit points. Returns {hidden: n, rolled: n}.
static func prepare_figures(rec: Dictionary) -> Dictionary:
	var out := {"hidden": 0, "rolled": 0}
	if not Play.has_map():
		return out
	var hidden_groups := {}
	for g: Variant in rec.get("groups", []):
		if g is Dictionary and not bool((g as Dictionary).get("visible", true)):
			hidden_groups[str((g as Dictionary).get("id", ""))] = true
	var doc := Play.active_map()
	var shown := MapLevels.active_id(doc)
	for e: Dictionary in MapLevels.all_tokens(doc):
		var t: Dictionary = e["token"]
		var touched := false
		if hidden_groups.has(str(t.get("group_id", ""))) and not bool(t.get("hidden", false)):
			t["hidden"] = true
			out["hidden"] = int(out["hidden"]) + 1
			touched = true
		if bool(t.get("hp_roll", false)):
			var hp := roll_hp(t)
			if hp > 0:
				t["hp"] = hp
				t["hp_max"] = hp
				out["rolled"] = int(out["rolled"]) + 1
				touched = true
		if touched and str(e["level"]) == shown:
			Play.get_view().update_token(str(t.get("id", "")))
	if int(out["hidden"]) + int(out["rolled"]) > 0:
		Play.mark_dirty()
	return out


## Rolled hit points of a figure from its stat block's hit dice (library creature / compendium monster); 0 = no dice.
static func roll_hp(t: Dictionary) -> int:
	var ref := ""
	if not str(t.get("creature_id", "")).is_empty():
		ref = "lib:" + str(t["creature_id"])
	elif not str(t.get("compendium_id", "")).is_empty():
		ref = "cmp:" + str(t["compendium_id"])
	if ref.is_empty():
		return 0
	var doc := EnemyDB.creature_doc(ref)
	var dice := str(doc.get("hit_dice", "")).strip_edges().replace(" ", "")
	if dice.is_empty():
		return 0
	var r := DiceEngine.roll(dice)
	if not bool(r.get("ok", false)):
		return 0
	return maxi(1, int(r.get("total", 1)))
