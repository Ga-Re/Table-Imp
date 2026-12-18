extends Node
## Scene editor package F1 (fixes left open by wave 1) — headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/scene_f1_test.gd
## A  room areas are MAP content: SceneRules.room_groups / is_room_region / free_regions / scene_content_count;
##    SceneMigration.migrate_map moves only tokens + FREE areas (a room area stays in the map file, the scene keeps its
##    `revealed` change of it), per level (a wall group of ANOTHER level does not make a room); map_has_setup
## B  the map editor's hint counts only tokens + free areas (a room made by walls + area of one group: no hint)
## C  SceneMigration.on_open: the scene editor (open_scene) and Play (_load_scene) migrate a map that still holds scene
##    content (headless only when switched on), a start point at the party marker lands in the scene; ensure_scene
## D  the map editor makes no tokens: library token pictures (drop / palette / "Characters + Token" / "To token" /
##    paste) become pictures on the Characters layer, creatures are refused; the scene editor still places tokens
## E  adventure packages carry the scene setup: overlay (SceneRules-clean, tokens → new encounter entries / NPCs),
##    groups, start points, triggers (→ new handout ids); imported maps with tokens are migrated into the scenes
## F  CampaignOps.duplicate_scene: groups / start points / triggers get new ids, every reference follows (encounter
##    entries, triggers, the copied overlay's tokens); the original stays unchanged

var failures := 0
var checks := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(MapOverlay.same(a, b), "%s (got %s, want %s)" % [msg, str(a), str(b)])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	get_tree().root.theme = AppTheme.build()
	_a_rules()
	_a_migration()
	await _b_hint()
	await _c_on_open()
	await _d_no_map_tokens()
	_e_packages()
	_f_duplicate()
	SceneMigration.on_open_headless = false
	print("scene_f1_test: %d checks, %d failures" % [checks, failures])

# ---------------------------------------------------------------- fixtures

func _png(name: String, c: Color) -> String:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(c)
	var p := App.cache_dir("scene_f1").path_join(name)
	img.save_png(p)
	return p


func _rect(r: Rect2) -> Array:
	return [[r.position.x, r.position.y], [r.end.x, r.position.y], [r.end.x, r.end.y], [r.position.x, r.end.y]]


func _wall(id: String, group: String, r: Rect2) -> Dictionary:
	var w := Model.wall()
	w["id"] = id
	w["points"] = _rect(r)
	w["closed"] = true
	w["group"] = group
	return w


func _region(id: String, group: String, r: Rect2) -> Dictionary:
	var rg := Model.region("Area " + id)
	rg["id"] = id
	rg["points"] = _rect(r)
	if not group.is_empty():
		rg["group"] = group
	return rg


func _tok(id: String, kind: String, pos: Vector2, extra: Dictionary = {}) -> Dictionary:
	var t := Model.token(id)
	t["id"] = id
	t["kind"] = kind
	t["pos"] = [pos.x, pos.y]
	t.merge(extra, true)
	return t


## A map with a room (walls + area of group "hall"), a free area, a token and a party marker.
func _room_map(name: String) -> String:
	var doc := Model.map(name, 2000, 1400)
	var hall := Rect2(100, 100, 600, 400)
	doc["walls"] = [_wall("w_hall", "hall", hall)]
	doc["regions"] = [_region("r_hall", "hall", hall), _region("r_free", "", Rect2(900, 100, 300, 300)), _region("r_orphan", "nowall", Rect2(900, 600, 200, 200))]
	doc["tokens"] = [_tok("t_bandit", "monster", Vector2(1000, 800)), _tok("t_party", "marker", Vector2(300, 300))]
	return str(Library.create_item("map", name, {"doc": doc})["id"])


func _ids(arr: Variant) -> Array:
	var out: Array = []
	for it: Variant in (arr if arr is Array else []):
		if it is Dictionary:
			out.append(str((it as Dictionary).get("id", "")))
	out.sort()
	return out


func _add_of(ov: Dictionary, lid: String, key: String) -> Array:
	var lv: Dictionary = (ov.get("levels", {}) as Dictionary).get(lid, {})
	return (lv.get("add", {}) as Dictionary).get(key, []) if lv.get("add") is Dictionary else []


func _campaign(title: String) -> Array:
	var c := Campaigns.create_campaign(title)
	var se := Campaigns.create_session(str(c["id"]), "One")
	return [c, se]


func _scene(cs: Array, title: String, map_id: String) -> Dictionary:
	var sc := Campaigns.create_scene(str(cs[0]["id"]), str(cs[1]["id"]), title)
	sc["map_id"] = map_id
	Campaigns.save_scene(sc)
	return sc

# ---------------------------------------------------------------- A

func _a_rules() -> void:
	var data := {"walls": [_wall("w1", "g1", Rect2(0, 0, 100, 100)), _wall("w2", "", Rect2(0, 0, 50, 50))],
		"regions": [_region("r1", "g1", Rect2(0, 0, 100, 100)), _region("r2", "", Rect2(0, 0, 10, 10)), _region("r3", "g9", Rect2(0, 0, 10, 10))],
		"tokens": [_tok("t1", "pc", Vector2.ZERO)]}
	eq(SceneRules.room_groups(data), {"g1": true}, "(A) room_groups: non-empty wall groups only")
	var groups := SceneRules.room_groups(data)
	check(SceneRules.is_room_region(data["regions"][0], groups), "(A) an area sharing its group with a wall is a room area")
	check(not SceneRules.is_room_region(data["regions"][1], groups), "(A) an area without a group is free")
	check(not SceneRules.is_room_region(data["regions"][2], groups), "(A) an area whose group no wall has is free")
	eq(_ids(SceneRules.free_regions(data)), ["r2", "r3"], "(A) free_regions")
	var sc := SceneRules.scene_content(data)
	check((sc["tokens"] as Array).size() == 1 and (sc["regions"] as Array).size() == 2, "(A) scene_content: tokens + free areas")
	# a level's wall group never makes an area of ANOTHER level a room
	var doc := {"walls": [], "regions": [_region("ra", "g2", Rect2(0, 0, 10, 10))], "tokens": [],
		"levels": [{"id": "main", "data": {}}, {"id": "up", "data": {"walls": [_wall("wu", "g2", Rect2(0, 0, 10, 10))], "regions": [_region("ru", "g2", Rect2(0, 0, 10, 10))], "tokens": []}}]}
	eq(SceneRules.scene_content_count(doc), 1, "(A) per level: the area of level main is free, the one on 'up' is a room")
	check(not SceneMigration.map_has_setup({"walls": [_wall("w", "g", Rect2(0, 0, 9, 9))], "regions": [_region("r", "g", Rect2(0, 0, 9, 9))], "tokens": []}), "(A) only a room: no scene content")


func _a_migration() -> void:
	var mid := _room_map("Hall map")
	var cs := _campaign("Rooms")
	var sc := _scene(cs, "In the hall", mid)
	var sdir := Campaigns.scene_dir(sc)
	# an old overlay: the hall revealed, the free area removed (legacy) → the hall's state stays a change of a map item
	var cc := MapOverlay.compose(Library.load_doc(mid), sdir, mid)
	var d: Dictionary = cc["doc"]
	for r: Dictionary in d["regions"]:
		if str(r["id"]) == "r_hall":
			r["revealed"] = true
	Store.ensure_dir(sdir)
	MapOverlay.save_file(sdir, MapOverlay.diff(cc["base"], d, {"base_id": mid}))
	check(SceneMigration.map_has_setup(Library.load_doc(mid)), "(A) fixture: the map holds scene content")
	var r := SceneMigration.migrate_map(mid)
	eq(int(r["tokens"]), 2, "(A) both tokens moved")
	eq(int(r["regions"]), 2, "(A) the two free areas moved, the room area not")
	var raw := Library.load_doc(mid)
	eq(_ids(raw["regions"]), ["r_hall"], "(A) the room area stays in the map file")
	check((raw["tokens"] as Array).is_empty(), "(A) the map file has no tokens")
	check(not SceneMigration.map_has_setup(raw), "(A) map_has_setup: false with only the room area left")
	var ov := MapOverlay.load_file(sdir)
	eq(_ids(_add_of(ov, "main", "regions")), ["r_free", "r_orphan"], "(A) the free areas are the scene's own")
	eq(_ids(_add_of(ov, "main", "tokens")), ["t_bandit", "t_party"], "(A) the tokens are the scene's own")
	var ch: Dictionary = (((ov.get("levels", {}) as Dictionary).get("main", {}) as Dictionary).get("change", {}) as Dictionary).get("regions", {})
	eq(ch.get("r_hall", {}), {"revealed": true}, "(A) the scene keeps its state of the room area")
	var comp: Dictionary = MapOverlay.compose(Library.load_doc(mid), sdir, mid)["doc"]
	var hall: Array = (comp["regions"] as Array).filter(func(x: Dictionary) -> bool: return str(x["id"]) == "r_hall")
	check(hall.size() == 1 and bool(hall[0]["revealed"]), "(A) composed: the hall is revealed in this scene")
	eq((Campaigns.find_scene(str(sc["id"])).get("start_points", []) as Array).size(), 1, "(A) ★1 at the party marker")
	eq(SceneMigration.migrate_map(mid)["regions"], 0, "(A) a second run moves nothing")

# ---------------------------------------------------------------- B

func _b_hint() -> void:
	var ed := MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1600, 1000)
	await frames(2)
	var doc := Model.map("Room only", 2000, 1400)
	doc["walls"] = [_wall("w_room", "room1", Rect2(100, 100, 500, 400))]
	doc["regions"] = [_region("r_room", "room1", Rect2(100, 100, 500, 400))]
	var mid := str(Library.create_item("map", "Room only", {"doc": doc})["id"])
	ed.open_map(mid)
	await frames(3)
	eq(ed.scene_list.leftovers(), 0, "(B) a room area is map content: nothing left over")
	var hint := ed.find_child("SceneHint", true, false) as Control
	check(hint == null or not hint.visible, "(B) no hint for a map with only rooms")
	ed.add_items("area", [{"kind": "region", "item": _region("r_free", "", Rect2(900, 100, 200, 200))}])
	await frames(2)
	eq(ed.scene_list.leftovers(), 1, "(B) a free area counts")
	hint = ed.find_child("SceneHint", true, false) as Control
	check(hint != null and hint.visible, "(B) …and shows the hint")
	ed.undo()
	await frames(2)
	check(not hint.visible, "(B) gone with the free area")
	ed.queue_free()
	await frames(2)

# ---------------------------------------------------------------- C

func _c_on_open() -> void:
	var cs := _campaign("Open")
	# headless default: nothing happens on open / load
	SceneMigration.on_open_headless = false
	var m0 := _room_map("Quiet map")
	var s0 := _scene(cs, "Quiet", m0)
	eq(SceneMigration.on_open(s0), {}, "(C) headless without the switch: on_open does nothing")
	check(SceneMigration.map_has_setup(Library.load_doc(m0)), "(C) …the map keeps its tokens")
	eq(SceneMigration.ensure_scene({"map_id": ""}), {}, "(C) ensure_scene: no map → nothing")
	SceneMigration.on_open_headless = true
	# the scene editor: opening the scene migrates the map first
	var m1 := _room_map("Editor map")
	var s1 := _scene(cs, "Editor scene", m1)
	var other := _scene(cs, "Same map, other scene", m1)
	var ed := SceneEditorView.new()
	add_child(ed)
	await frames(3)
	ed.open({"scene_id": str(s1["id"])})
	await frames(3)
	check(ed.scene.active() and ed.scene.scene_id() == str(s1["id"]), "(C) the scene is open")
	check(not SceneMigration.map_has_setup(Library.load_doc(m1)), "(C) opening migrated the map file")
	check(not ed.find("token", "t_bandit").is_empty() and ed.origin_of("token", "t_bandit") == "scene", "(C) the bandit is the scene's own token in the editor")
	check(ed.origin_of("region", "r_hall") != "scene" and ed.origin_of("region", "r_free") == "scene", "(C) the room area is a map item, the free area the scene's")
	eq(_ids(_add_of(MapOverlay.load_file(Campaigns.scene_dir(other)), "main", "tokens")), ["t_bandit", "t_party"], "(C) the other scene on that map got the setup too")
	eq((ed.record_value("start_points", []) as Array).size(), 1, "(C) the editor's record has the start point from the marker")
	ed.queue_free()
	await frames(2)
	# Play: loading a scene migrates its map first
	var m2 := _room_map("Play map")
	var s2 := _scene(cs, "Play scene", m2)
	Play.start_scene(Campaigns.find_scene(str(s2["id"])))
	await frames(3)
	check(not SceneMigration.map_has_setup(Library.load_doc(m2)), "(C) Play: the map file was migrated before loading")
	check(Play.tokens().any(func(t: Dictionary) -> bool: return str(t.get("id", "")) == "t_bandit"), "(C) Play shows the bandit (now from the scene)")
	eq((Play.active_scene().get("start_points", []) as Array).size(), 1, "(C) Play's scene record has the start point")
	Play.stop()
	await frames(2)

# ---------------------------------------------------------------- D

func _d_no_map_tokens() -> void:
	var tok_item := Library.import_file(_png("f1_knight.png", Color.STEEL_BLUE), {"category": "token"})
	var tid := str(tok_item["id"])
	var crea := Library.create_item("creature", "F1 Wolf", {"doc": Model.creature("F1 Wolf")})
	var ed := MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1600, 1000)
	await frames(2)
	ed.create_map("No tokens", 30, 20, 100.0)
	await frames(2)
	check(not ed.allows_tokens(), "(D) the map editor does not take tokens")
	ed.place_assets([tid], Vector2(500, 500))
	check(ed.arr("token").is_empty(), "(D) a dropped token picture is no token …")
	var objs: Array = ed.arr("object").filter(func(o: Dictionary) -> bool: return str(o.get("asset_id", "")) == tid)
	check(objs.size() == 1 and ed.assets.frame_of("object", objs[0]) == "character", "(D) …but a picture on the Characters layer")
	ed.place_assets([str(crea["id"])], Vector2(700, 500))
	check(ed.arr("token").is_empty() and ed.arr("object").size() == 1, "(D) a creature is refused (scene editor)")
	var p3: Array = ed.assets.place([tid], Vector2(900, 500), "character", LibDrop.CHAR_TOKEN)
	check(p3.size() == 1 and str(p3[0]["kind"]) == "object", "(D) Characters + Token in the map editor: a picture")
	var p4: Array = ed.assets.place([tid], Vector2(1100, 500), "prop")
	var c4 := ed.assets.to_layer([{"kind": "object", "id": str(p4[0]["id"])}], "character", LibDrop.CHAR_TOKEN)
	check(c4.size() == 1 and str(c4[0]["kind"]) == "object" and ed.assets.frame_of("object", ed.find("object", str(c4[0]["id"]))) == "character", "(D) 'To token' keeps a picture (on Characters)")
	ed.use_asset(tok_item)
	check(ed.tool != null and ed.tool.id == "object", "(D) the palette hands a token picture to the object tool")
	ed.use_asset(crea)
	check(ed.tool != null and ed.tool.id == "object", "(D) …a creature does not switch tools")
	# the wheel never asks "Token / Picture" here
	var w := ed.ask_drop_layer([tid], Vector2(1300, 700), Vector2(500, 400), false)
	var had_wheel := w != null
	var n0 := ed.arr("object").size()
	if w != null:
		w.choose("character")
	await frames(1)
	check(had_wheel and ed.arr("object").size() == n0 + 1 and ed.arr("token").is_empty(), "(D) the wheel's Characters places a picture at once (%d → %d objects, %d tokens)" % [n0, ed.arr("object").size(), ed.arr("token").size()])
	# paste of a token from the scene editor's clipboard
	var t := _tok("t_clip", "monster", Vector2(400, 900), {"asset_id": tid})
	var bare := _tok("t_bare", "monster", Vector2(600, 900))
	MapClipboard.put([{"kind": "token", "item": t}, {"kind": "token", "item": bare}], "editor", 100.0)
	var n1 := ed.arr("object").size()
	ed.paste(Vector2(800, 900))
	check(ed.arr("token").is_empty(), "(D) pasted tokens are no tokens here")
	eq(ed.arr("object").size(), n1 + 1, "(D) the one with a picture comes in as a picture, the bare one is left out")
	MapClipboard.clear()
	ed.queue_free()
	await frames(2)
	# the scene editor still places tokens
	var mid := str(Library.create_item("map", "F1 scene map", {"doc": Model.map("F1 scene map", 2000, 1400)})["id"])
	var cs := _campaign("Tokens")
	var sc := _scene(cs, "Tokens here", mid)
	var se := SceneEditorView.new()
	add_child(se)
	await frames(3)
	se.open({"scene_id": str(sc["id"])})
	await frames(3)
	check(se.allows_tokens(), "(D) the scene editor takes tokens")
	var p5: Array = se.assets.place([tid], Vector2(900, 500), "character", LibDrop.CHAR_TOKEN)
	check(p5.size() == 1 and str(p5[0]["kind"]) == "token", "(D) Characters + Token in the scene editor: a token")
	se.queue_free()
	await frames(2)

# ---------------------------------------------------------------- E

func _e_packages() -> void:
	SceneMigration.on_open_headless = false
	var c := Campaigns.create_campaign("Ambush")
	var cid := str(c["id"])
	var mon := Library.create_item("creature", "Bandit", {"doc": Model.creature("Bandit")})
	var npc := NpcStore.create("Mira", {"world_id": str(c["world_id"]), "campaign_ids": [cid]})
	var npc_id := str(npc["id"])
	var mid := _room_map("Bridge")
	var se := Campaigns.create_session(cid, "Arrival")
	var sc := Campaigns.create_scene(cid, str(se["id"]), "At the bridge")
	sc["map_id"] = mid
	sc["handouts"] = [{"id": "h1", "title": "Letter", "asset_id": "", "note_id": "", "shown": false}]
	var enc := Model.encounter_entry("Bandit")
	enc["id"] = "e1"
	enc["creature_id"] = str(mon["id"])
	enc["group_id"] = "g1"
	sc["encounter"] = [enc]
	var grp := Model.scene_group("Bandits", "enemies")
	grp["id"] = "g1"
	sc["groups"] = [grp]
	sc["start_points"] = [Model.start_point(Vector2(300, 300), "main")]
	var trig := SceneFlow.new_trigger("Letter", "manual")
	var fx := SceneFlow.new_effect("handout")
	fx["handout_id"] = "h1"
	var fx2 := SceneFlow.new_effect("group_appears")
	fx2["group_id"] = "g1"
	trig["then"] = [fx, fx2]
	sc["triggers"] = [trig]
	sc["npc_ids"] = [npc_id]
	sc["party_order"] = ["someone"]
	Campaigns.save_scene(sc)
	# the scene's own overlay: an enemy of the encounter and the NPC (the map file still has its old tokens: unmigrated)
	var sdir := Campaigns.scene_dir(sc)
	var ov := {"version": MapOverlay.VERSION, "base_id": mid, "levels": {"main": {"add": {"tokens": [
		_tok("s_bandit", "monster", Vector2(1100, 900), {"entry_id": "e1", "group_id": "g1", "creature_id": str(mon["id"])}),
		_tok("s_mira", "npc", Vector2(1200, 900), {"npc_id": npc_id})]}}}}
	Store.ensure_dir(sdir)
	MapOverlay.save_file(sdir, ov)
	var path := App.cache_dir("scene_f1").path_join("ambush.timp")
	var b := Packages.build(path, {"title": "Ambush", "author": "GM"}, [["campaign", cid]])
	check(bool(b.get("ok", false)), "(E) the adventure package is built (%s)" % str(b.get("error", "")))
	var res := Packages.install(Packages.inspect(path), {"world_id": "new"})
	eq(int(res.get("failed", -1)), 0, "(E) everything imported")
	var camps := Campaigns.list_campaigns().filter(func(x: Dictionary) -> bool: return x.get("package") is Dictionary and str(x.get("name", "")).begins_with("Ambush"))
	check(camps.size() == 1, "(E) the imported campaign")
	if camps.is_empty():
		return
	var ncid := str(camps[0]["id"])
	var ss := Campaigns.list_sessions(ncid)
	var nsc: Dictionary = Campaigns.list_scenes(ncid, str(ss[0]["id"]))[0]
	var nmid := str(nsc.get("map_id", ""))
	check(not nmid.is_empty() and nmid != mid, "(E) the scene's map came along")
	eq(_ids(nsc.get("groups", [])), ["g1"], "(E) groups came along")
	eq((nsc.get("start_points", []) as Array).size(), 1, "(E) start points came along (the marker adds none)")
	eq(nsc.get("party_order", []), [], "(E) party order: an id of no character is dropped (real characters travel: packages_world_test)")
	var nh := str(((nsc["handouts"] as Array)[0] as Dictionary)["id"])
	var neid := str(((nsc["encounter"] as Array)[0] as Dictionary)["id"])
	check(nh != "h1" and neid != "e1", "(E) handouts / encounter entries got new ids")
	var nt: Dictionary = (nsc["triggers"] as Array)[0]
	eq(str((nt["then"] as Array)[0].get("handout_id", "")), nh, "(E) the trigger points at the new handout")
	eq(str((nt["then"] as Array)[1].get("group_id", "")), "g1", "(E) …and at its group")
	var nnpc := str((nsc.get("npc_ids", []) as Array)[0]) if not (nsc.get("npc_ids", []) as Array).is_empty() else ""
	check(not nnpc.is_empty() and nnpc != npc_id and str(NpcStore.get_npc(nnpc).get("name", "")) == "Mira", "(E) npc_ids point at the imported NPC")
	var nov := MapOverlay.load_file(Campaigns.scene_dir(nsc))
	check(SceneRules.is_clean(nov) and str(nov.get("base_id", "")) == nmid, "(E) the overlay is clean and made for the imported map")
	var toks := _add_of(nov, "main", "tokens")
	var by := {}
	for t: Dictionary in toks:
		by[str(t["id"])] = t
	check(by.has("s_bandit") and str(by["s_bandit"].get("entry_id", "")) == neid, "(E) the enemy token points at the new encounter entry")
	check(by.has("s_bandit") and str(by["s_bandit"].get("creature_id", "")) != str(mon["id"]) and str(Library.get_item(str(by["s_bandit"].get("creature_id", ""))).get("name", "")) == "Bandit", "(E) …and at the imported monster")
	check(by.has("s_mira") and str(by["s_mira"].get("npc_id", "")) == nnpc, "(E) the NPC token points at the imported NPC")
	check(by.has("t_bandit") and by.has("t_party"), "(E) the imported map's tokens were migrated into the scene")
	var nraw := Library.load_doc(nmid)
	check(not SceneMigration.map_has_setup(nraw) and _ids(nraw["regions"]) == ["r_hall"], "(E) the imported map keeps only its room area")

# ---------------------------------------------------------------- F

func _f_duplicate() -> void:
	var mid := str(Library.create_item("map", "Dup map", {"doc": Model.map("Dup map", 2000, 1400)})["id"])
	var cs := _campaign("Dup")
	var sc := _scene(cs, "Original", mid)
	sc["handouts"] = [{"id": "h1", "title": "Note", "asset_id": "", "note_id": "", "shown": false}]
	var enc := Model.encounter_entry("Goblin")
	enc["id"] = "e1"
	enc["group_id"] = "g1"
	sc["encounter"] = [enc]
	var grp := Model.scene_group("Goblins", "enemies")
	grp["id"] = "g1"
	sc["groups"] = [grp]
	var sp := Model.start_point(Vector2(100, 100), "")
	sp["id"] = "sp1"
	sc["start_points"] = [sp]
	var trig := SceneFlow.new_trigger("Go", "manual")
	trig["id"] = "tr1"
	var fx := SceneFlow.new_effect("handout")
	fx["handout_id"] = "h1"
	var fx2 := SceneFlow.new_effect("group_appears")
	fx2["group_id"] = "g1"
	trig["then"] = [fx, fx2]
	sc["triggers"] = [trig]
	Campaigns.save_scene(sc)
	var sdir := Campaigns.scene_dir(sc)
	Store.ensure_dir(sdir)
	MapOverlay.save_file(sdir, {"version": MapOverlay.VERSION, "base_id": mid, "levels": {"main": {"add": {"tokens": [
		_tok("gob", "monster", Vector2(500, 500), {"entry_id": "e1", "group_id": "g1"})]}}}})
	var copy := CampaignOps.duplicate_scene(Campaigns.find_scene(str(sc["id"])))
	check(not copy.is_empty(), "(F) duplicated")
	var nc := Campaigns.find_scene(str(copy["id"]))
	var ng := str(((nc["groups"] as Array)[0] as Dictionary)["id"])
	var nsp := str(((nc["start_points"] as Array)[0] as Dictionary)["id"])
	var ntr: Dictionary = (nc["triggers"] as Array)[0]
	var nh := str(((nc["handouts"] as Array)[0] as Dictionary)["id"])
	var ne: Dictionary = (nc["encounter"] as Array)[0]
	check(ng != "g1" and nsp != "sp1" and str(ntr["id"]) != "tr1", "(F) groups, start points and triggers got new ids")
	eq(str(ne.get("group_id", "")), ng, "(F) the encounter entry follows its group")
	eq(str((ntr["then"] as Array)[0].get("handout_id", "")), nh, "(F) the trigger follows the new handout")
	eq(str((ntr["then"] as Array)[1].get("group_id", "")), ng, "(F) …and the new group")
	var t: Dictionary = _add_of(MapOverlay.load_file(Campaigns.scene_dir(nc)), "main", "tokens")[0]
	check(str(t.get("entry_id", "")) == str(ne["id"]) and str(t.get("group_id", "")) == ng, "(F) the copied overlay's token follows entry and group")
	var t0: Dictionary = _add_of(MapOverlay.load_file(sdir), "main", "tokens")[0]
	check(str(t0.get("entry_id", "")) == "e1" and str(t0.get("group_id", "")) == "g1", "(F) the original overlay is unchanged")
	var orig := Campaigns.find_scene(str(sc["id"]))
	check(str(((orig["groups"] as Array)[0] as Dictionary)["id"]) == "g1" and str(((orig["triggers"] as Array)[0] as Dictionary)["id"]) == "tr1", "(F) the original record is unchanged")
