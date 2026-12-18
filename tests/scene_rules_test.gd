extends Node
## Scene editor P2: SceneRules — the states-only rule for scene overlays. Pure, headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/scene_rules_test.gd
## A  filter_overlay keeps the state fields of map items (door_state, light enabled / anim_off, sound enabled, region
##    revealed, roof hidden, object switches) and drops every other field change (positions, radii, names …)
## B  removals of map items, order hints, adds of other kinds (walls, drawings, paths, images, layers), sections other
##    than environment, shared other than fog and rasters are dropped — with counts; base_id / base_sig / prep_fog stay
## C  a null patch of a state field ("back to the map's value") stays; empty parts vanish; multi-level overlays
## D  allowed(base, edited): the composed document keeps the map's geometry, the scene's states and its own items
## E  idempotent: filtering a filtered overlay drops nothing (is_clean); a JSON round trip changes nothing
## F  helpers: state_fields / is_state_field / can_add / can_edit / can_move / can_delete

var failures := 0
var checks := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(MapOverlay.same(a, b), "%s (got %s, want %s)" % [msg, str(a), str(b)])


func run() -> void:
	_a_b_filter()
	_c_null_and_levels()
	_d_allowed()
	_e_idempotent()
	_f_helpers()
	print("scene_rules_test: %d checks, %d failures" % [checks, failures])

# ---------------------------------------------------------------- fixtures

func _item(it: Dictionary, id: String, pos := Vector2(100, 100)) -> Dictionary:
	it["id"] = id
	if it.has("pos"):
		it["pos"] = [pos.x, pos.y]
	return it


func _region(id: String, rect: Rect2) -> Dictionary:
	var r := Model.region("Room " + id)
	r["id"] = id
	r["points"] = [[rect.position.x, rect.position.y], [rect.end.x, rect.position.y], [rect.end.x, rect.end.y], [rect.position.x, rect.end.y]]
	return r


func _base() -> Dictionary:
	var d := Model.map("Bridge", 2000, 1500)
	MapOverlay.normalize(d)
	var w := Model.wall("solid")
	w["id"] = "w1"
	w["points"] = [[0.0, 0.0], [0.0, 500.0]]
	var door := Model.wall("door")
	door["id"] = "d1"
	door["points"] = [[100.0, 0.0], [200.0, 0.0]]
	d["walls"] = [w, door]
	d["lights"] = [_item(Model.light(), "l1")]
	d["sounds"] = [_item(Model.sound("snd"), "s1")]
	d["objects"] = [_item(Model.map_object("barrel"), "o1"), _item(Model.map_object("crate"), "o2", Vector2(300, 300))]
	d["regions"] = [_region("r1", Rect2(0, 0, 400, 400))]
	var roof := Model.roof("tile")
	roof["id"] = "rf1"
	d["roofs"] = [roof]
	d["tokens"] = [_item(Model.token("Guard"), "t1")]
	return d


func _find(doc: Dictionary, key: String, id: String) -> Dictionary:
	for it: Variant in doc.get(key, []):
		if it is Dictionary and str((it as Dictionary).get("id", "")) == id:
			return it
	return {}


## The edited scene version: every kind of change a scene (or an old scene mode) could make.
func _edited(base: Dictionary) -> Dictionary:
	var e := base.duplicate(true)
	_find(e, "walls", "w1")["points"] = [[50.0, 0.0], [50.0, 500.0]]        # moved wall: dropped
	_find(e, "walls", "d1")["door_state"] = Model.DOOR_LOCKED                  # state: kept
	_find(e, "walls", "d1")["sight"] = 0                                       # channel: dropped
	var l := _find(e, "lights", "l1")
	l["enabled"] = false                                                       # state
	l["anim_off"] = true                                                       # state
	l["bright"] = 9.0                                                          # dropped
	var s := _find(e, "sounds", "s1")
	s["enabled"] = false                                                       # state
	s["radius"] = 20.0                                                         # dropped
	var o := _find(e, "objects", "o1")
	o["switches"] = {"fire": true}                                             # state
	o["pos"] = [900.0, 900.0]                                                  # dropped
	var r := _find(e, "regions", "r1")
	r["revealed"] = true                                                       # state
	r["name"] = "Renamed"                                                      # dropped
	_find(e, "roofs", "rf1")["hidden"] = true                                  # state
	_find(e, "tokens", "t1")["pos"] = [700.0, 700.0]                           # map token moved: dropped
	(e["objects"] as Array).erase(_find(e, "objects", "o2"))                   # removal: dropped
	# the scene's own items
	(e["tokens"] as Array).append(_item(Model.token("Bandit"), "st1", Vector2(500, 500)))
	(e["objects"] as Array).append(_item(Model.map_object("campfire"), "so1", Vector2(600, 600)))
	(e["lights"] as Array).append(_item(Model.light(), "sl1", Vector2(600, 600)))
	(e["sounds"] as Array).append(_item(Model.sound("crackle"), "ss1", Vector2(600, 600)))
	(e["regions"] as Array).append(_region("sr1", Rect2(500, 500, 200, 200)))
	(e["notes"] as Array).append(_item(Model.map_note("Ferry"), "sn1"))
	(e["lights"] as Array).reverse()                                           # order: dropped
	# adds of kinds a scene never adds
	var nw := Model.wall("solid")
	nw["id"] = "sw1"
	nw["points"] = [[10.0, 10.0], [20.0, 20.0]]
	(e["walls"] as Array).append(nw)
	var dr := Model.drawing("line")
	dr["id"] = "sd1"
	(e["drawings"] as Array).append(dr)
	# sections / shared
	(e["grid"] as Dictionary)["px"] = 77.0
	(e["environment"] as Dictionary)["darkness"] = 0.7
	(e["fog"] as Dictionary)["enabled"] = not bool((base["fog"] as Dictionary).get("enabled", false))
	return e

# ---------------------------------------------------------------- A / B

func _a_b_filter() -> void:
	var base := _base()
	var e := _edited(base)
	var ov := MapOverlay.diff(base, e, {"base_id": "m1", "base_sig": "sig", "prep_fog": MapOverlay.PREP_FOG})
	ov["rasters"] = {"terrain:main": "map_terrain.png"}
	(ov.get_or_add("shared", {}) as Dictionary)["frames"] = {"prop": {"locked": true}}
	var f := SceneRules.filter_overlay(ov)
	var out: Dictionary = f["overlay"]
	var dropped: Dictionary = f["dropped"]
	var lv: Dictionary = (out.get("levels", {}) as Dictionary).get("main", {})
	var change: Dictionary = lv.get("change", {})
	# A: states kept, other fields dropped
	eq((change.get("walls", {}) as Dictionary).get("d1"), {"door_state": Model.DOOR_LOCKED}, "(A) door: only door_state")
	check(not (change.get("walls", {}) as Dictionary).has("w1"), "(A) a moved map wall is not part of the scene")
	eq((change.get("lights", {}) as Dictionary).get("l1"), {"enabled": false, "anim_off": true}, "(A) light: enabled + anim_off")
	eq((change.get("sounds", {}) as Dictionary).get("s1"), {"enabled": false}, "(A) sound: enabled")
	eq((change.get("objects", {}) as Dictionary).get("o1"), {"switches": {"fire": true}}, "(A) object: switches only")
	eq((change.get("regions", {}) as Dictionary).get("r1"), {"revealed": true}, "(A) region: revealed only")
	eq((change.get("roofs", {}) as Dictionary).get("rf1"), {"hidden": true}, "(A) roof: hidden")
	check(not change.has("tokens"), "(A) a moved MAP token is no scene change")
	# B: what goes
	check(not lv.has("remove") and not lv.has("order"), "(B) no removals, no order hints")
	var add: Dictionary = lv.get("add", {})
	for key: String in ["tokens", "objects", "lights", "sounds", "regions", "notes"]:
		check((add.get(key, []) as Array).size() == 1, "(B) the scene's own %s stay (%s)" % [key, str(add.get(key))])
	check(not add.has("walls") and not add.has("drawings"), "(B) a scene adds no walls / drawings")
	var secs: Dictionary = (out.get("sections", {}) as Dictionary).get("main", {})
	eq(secs.keys(), ["environment"], "(B) sections: environment only")
	eq((out.get("shared", {}) as Dictionary).keys(), ["fog"], "(B) shared: fog only")
	check(not out.has("rasters"), "(B) no painted masks")
	eq(out.get("base_id"), "m1", "(B) base_id stays")
	eq(out.get("base_sig"), "sig", "(B) base_sig stays")
	eq(out.get("prep_fog"), MapOverlay.PREP_FOG, "(B) prep_fog (the scene's initial fog) stays")
	# counts: wall points + door sight + light bright + sound radius + object pos + region name + token pos = 7 fields
	eq(int(dropped["change"]), 7, "(B) dropped field changes")
	eq(int(dropped["remove"]), 1, "(B) dropped removals")
	eq(int(dropped["order"]), 1, "(B) dropped order hints")
	eq(int(dropped["add"]), 2, "(B) dropped adds (wall + drawing)")
	eq(int(dropped["sections"]), 1, "(B) dropped sections (grid)")
	eq(int(dropped["shared"]), 1, "(B) dropped shared (frames)")
	eq(int(dropped["rasters"]), 1, "(B) dropped rasters")
	eq(int(dropped["total"]), 14, "(B) total")
	check((ov["levels"]["main"] as Dictionary).has("remove") and ov.has("rasters"), "(B) the input overlay is unchanged")

# ---------------------------------------------------------------- C

func _c_null_and_levels() -> void:
	var ov := {"version": 1, "levels": {
		"main": {"change": {"lights": {"l1": {"anim_off": null, "pos": [1, 2]}}, "walls": {"w1": {"points": []}}}},
		"up": {"change": {"walls": {"d9": {"door_state": 1}}}, "add": {"tokens": [{"id": "x", "pos": [0, 0]}], "paths": [{"id": "p"}]}},
		"gone": {"remove": {"walls": ["w7"]}}},
		"sections": {"up": {"environment": {"darkness": 0.4}, "terrain": {"file": "x"}, "level": {"name": "Attic"}}, "main": {"environment": {}}}}
	var f := SceneRules.filter_overlay(ov)
	var out: Dictionary = f["overlay"]
	check((((out["levels"] as Dictionary)["main"] as Dictionary)["change"]["lights"]["l1"] as Dictionary).has("anim_off"), "(C) a null patch of a state field stays")
	eq(out["levels"]["main"]["change"]["lights"]["l1"]["anim_off"], null, "(C) …as null")
	check(not (out["levels"]["main"]["change"] as Dictionary).has("walls"), "(C) an emptied change key vanishes")
	eq(out["levels"]["up"]["change"]["walls"]["d9"], {"door_state": 1}, "(C) the second level keeps its door state")
	eq((out["levels"]["up"]["add"] as Dictionary).keys(), ["tokens"], "(C) the second level keeps its tokens, not its paths")
	check(not (out["levels"] as Dictionary).has("gone"), "(C) a level with nothing left vanishes")
	eq(out["sections"], {"up": {"environment": {"darkness": 0.4}}}, "(C) per-level sections: environment only; an empty patch is no drop")
	eq(int(f["dropped"]["sections"]), 2, "(C) terrain + level entry dropped")

# ---------------------------------------------------------------- D

func _d_allowed() -> void:
	var base := _base()
	var r := SceneRules.allowed(base, _edited(base), {"base_id": "m1"})
	var doc: Dictionary = r["doc"]
	eq(_find(doc, "walls", "w1")["points"], [[0.0, 0.0], [0.0, 500.0]], "(D) the map wall stays where the map has it")
	eq(_find(doc, "walls", "d1")["door_state"], Model.DOOR_LOCKED, "(D) the scene's door state")
	eq(_find(doc, "walls", "d1")["sight"], Model.WALL_PRESETS["door"]["sight"], "(D) the door's channels are the map's")
	check(not _find(doc, "objects", "o2").is_empty(), "(D) a removed map object is back")
	eq(_find(doc, "objects", "o1")["pos"], [100.0, 100.0], "(D) the map object stays in place")
	eq(_find(doc, "objects", "o1")["switches"], {"fire": true}, "(D) …with the scene's switch state")
	eq(_find(doc, "tokens", "t1")["pos"], [100.0, 100.0], "(D) the map token is not moved")
	check(not _find(doc, "tokens", "st1").is_empty() and not _find(doc, "notes", "sn1").is_empty(), "(D) the scene's token and note pin")
	check(_find(doc, "walls", "sw1").is_empty() and _find(doc, "drawings", "sd1").is_empty(), "(D) no scene wall / drawing")
	eq((doc["grid"] as Dictionary)["px"], (base["grid"] as Dictionary)["px"], "(D) the map's grid")
	eq((doc["environment"] as Dictionary)["darkness"], 0.7, "(D) the scene's darkness")
	eq((doc["fog"] as Dictionary)["enabled"], not bool((base["fog"] as Dictionary).get("enabled", false)), "(D) the scene's fog setting")
	eq(int(r["dropped"]["total"]), 12, "(D) dropped count (no rasters / frames here)")

# ---------------------------------------------------------------- E

func _e_idempotent() -> void:
	var base := _base()
	var ov := MapOverlay.diff(base, _edited(base), {"base_id": "m1"})
	check(not SceneRules.is_clean(ov), "(E) the raw overlay is not clean")
	var once: Dictionary = SceneRules.filter_overlay(ov)["overlay"]
	var twice := SceneRules.filter_overlay(once)
	eq(twice["overlay"], once, "(E) filtering twice = once")
	eq(int(twice["dropped"]["total"]), 0, "(E) nothing dropped the second time")
	check(SceneRules.is_clean(once), "(E) is_clean")
	var rt: Variant = JSON.parse_string(JSON.stringify(once))
	check(rt is Dictionary and SceneRules.is_clean(rt), "(E) clean after a JSON round trip")
	eq(SceneRules.filter_overlay({})["overlay"], {}, "(E) an empty overlay stays empty")
	check(MapOverlay.is_empty(SceneRules.filter_overlay({"version": 1, "levels": {"main": {"order": {"walls": ["a"]}}}})["overlay"]), "(E) an overlay of only forbidden things is empty (no file)")

# ---------------------------------------------------------------- F

func _f_helpers() -> void:
	eq(SceneRules.state_fields("light"), ["enabled", "anim_off"], "(F) light state fields")
	eq(SceneRules.state_fields("token"), [], "(F) tokens have no map state fields")
	check(SceneRules.is_state_field("wall", "door_state") and not SceneRules.is_state_field("wall", "points"), "(F) is_state_field")
	check(SceneRules.can_add("tokens") and SceneRules.can_add("token") and SceneRules.can_add("note"), "(F) can_add by key and kind")
	check(not SceneRules.can_add("wall") and not SceneRules.can_add("paths") and not SceneRules.can_add("roof"), "(F) no walls / paths / roofs")
	check(SceneRules.can_edit("light", "scene", "bright") and not SceneRules.can_edit("light", "map", "bright"), "(F) can_edit: own light fully, map light not its radius")
	check(SceneRules.can_edit("light", "changed", "enabled") and SceneRules.can_edit("object", "map", "switches"), "(F) can_edit: states of map items")
	check(not SceneRules.can_edit("wall", "scene", "points"), "(F) a scene never owns walls")
	check(SceneRules.can_move("token", "scene") and not SceneRules.can_move("token", "map") and not SceneRules.can_move("object", "changed"), "(F) can_move")
	check(SceneRules.can_delete("region", "scene") and not SceneRules.can_delete("region", "map"), "(F) can_delete")
