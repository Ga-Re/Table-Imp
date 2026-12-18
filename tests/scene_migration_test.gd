extends Node
## Scene editor P2: SceneMigration — map tokens / areas become the start setup of the scenes using the map, scene overlays
## keep only states (SceneRules). Workspace data, headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/scene_migration_test.gd
## A  run(): a map with tokens + regions used by three scenes — every scene composes the SAME tokens / regions as before
##    (ids and positions preserved, its own moves / removals / additions respected), they live in the scene overlays'
##    `add` now and the map file has none; a scene without an overlay gets one; ★1 at the party marker for a scene
##    without start points (a scene that has one keeps it); a moved wall of an old scene overlay is dropped, its door
##    state stays
## B  a multi-level map: the tokens of the second level go into that level's `add`
## C  a map no scene uses is untouched (same file); an overlay PARKED for the migrated map gets the setup too; the
##    overlay of another map without tokens is only filtered
## D  backup: <ws>/backups/scene-editor-<stamp>/ holds the original map files, overlays and scene records it changed
## E  idempotence: a second run changes nothing (no backup, same files); run_once runs once per workspace (setting)
## F  adopt_map_for_new_scene: a new scene on a map that still has tokens takes them (unsaved record too)
## G  WikiText.mentions: an NPC page lists the scenes whose npc_ids hold the NPC ("Appears in", placed = true)
## H  P8 review: run_once waits for the library index (Library.loaded) and only then remembers the workspace; an overlay
##    PARKED for a map no scene uses that still holds tokens keeps its token changes / removals (they count when the
##    scene goes back to that map); an overlay of a map that is not in the library is left as it is; a second pass over
##    a map file restored from the backup does not bring back what a scene had removed (setup_from marker)

var failures := 0
var checks := 0
var m1 := ""        # camp: tokens + region, three scenes
var m2 := ""        # tower: two levels, tokens on both
var m3 := ""        # unused: tokens, no scene
var m4 := ""        # cellar: no tokens; scene 6 uses it and keeps a parked overlay of m1
var c: Dictionary = {}
var se: Dictionary = {}
var s1: Dictionary = {}   # m1, no overlay
var s2: Dictionary = {}   # m1, overlay: goblin moved, region removed, own token, wall moved, door locked
var s3: Dictionary = {}   # m1, already has a start point
var s4: Dictionary = {}   # m2
var s6: Dictionary = {}   # m4 + parked overlay of m1
var m5 := ""        # orcs: tokens, no scene uses it now; s7 keeps a parked overlay of it
var s7: Dictionary = {}   # m4 + parked overlay of m5 (o1 moved, o2 removed)
var s8: Dictionary = {}   # a map id the library does not know, overlay with token changes
var _md5_parked := ""
var _md5_unknown := ""


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(MapOverlay.same(a, b), "%s (got %s, want %s)" % [msg, str(a), str(b)])


func run() -> void:
	await Library.wait_idle()
	_fixture()
	var before := {}
	for sc: Dictionary in [s1, s2, s3, s4]:
		before[str(sc["id"])] = _setup_of(sc)
	var md5_m3 := _md5(m3)
	_md5_parked = FileAccess.get_md5(MapOverlay.path(MapOverlay.park_dir(Campaigns.scene_dir(s7), m5)))
	_md5_unknown = FileAccess.get_md5(MapOverlay.path(Campaigns.scene_dir(s8)))
	var r := SceneMigration.run()
	_a_camp(r, before)
	_b_levels(before)
	_c_untouched(md5_m3)
	_d_backup(r)
	_e_idempotent()
	_f_adopt()
	_g_mentions()
	_h_review(r)
	print("scene_migration_test: %d checks, %d failures" % [checks, failures])

# ---------------------------------------------------------------- fixtures

func _md5(id: String) -> String:
	return FileAccess.get_md5(Library.doc_path(id))


func _token(name: String, id: String, pos: Vector2, kind := "monster") -> Dictionary:
	var t := Model.token(name)
	t["id"] = id
	t["kind"] = kind
	t["pos"] = [pos.x, pos.y]
	return t


func _region(id: String, rect: Rect2) -> Dictionary:
	var r := Model.region("Room " + id)
	r["id"] = id
	r["points"] = [[rect.position.x, rect.position.y], [rect.end.x, rect.position.y], [rect.end.x, rect.end.y], [rect.position.x, rect.end.y]]
	return r


func _find(arr: Variant, id: String) -> Dictionary:
	for it: Variant in (arr if arr is Array else []):
		if it is Dictionary and str((it as Dictionary).get("id", "")) == id:
			return it
	return {}


func _scene(title: String, map_id: String) -> Dictionary:
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), title)
	sc["map_id"] = map_id
	Campaigns.save_scene(sc)
	return sc


## Build a scene overlay the way the old scene mode did: compose, mutate, diff (unfiltered), save.
func _overlay(dir: String, map_id: String, mutate: Callable) -> void:
	var cc := MapOverlay.compose(Library.load_doc(map_id), dir, "")
	var d: Dictionary = cc["doc"]
	mutate.call(d)
	Store.ensure_dir(dir)
	MapOverlay.save_file(dir, MapOverlay.diff(cc["base"], d, {"base_id": map_id}))


## {level id: {tokens: {id: pos}, regions: {id: points}}} of a scene's composed map (what Play would show).
func _setup_of(sc: Dictionary) -> Dictionary:
	var s := Campaigns.find_scene(str(sc["id"]))
	var mid := str(s.get("map_id", ""))
	var doc: Dictionary = MapOverlay.compose(Library.load_doc(mid), Campaigns.scene_dir(s), mid)["doc"]
	var out := {}
	for lid in MapLevels.ids(doc):
		var data := MapLevels.data_of(doc, lid)
		var toks := {}
		for t: Variant in data.get("tokens", []):
			toks[str((t as Dictionary)["id"])] = (t as Dictionary)["pos"]
		var regs := {}
		for rg: Variant in data.get("regions", []):
			regs[str((rg as Dictionary)["id"])] = (rg as Dictionary)["points"]
		out[lid] = {"tokens": toks, "regions": regs}
	return out


func _fixture() -> void:
	# m1: camp with a party marker, two goblins, a room, a wall and a door
	var d1 := Model.map("Camp", 2000, 1500)
	d1["tokens"] = [_token("Party", "mk", Vector2(300, 400), "marker"), _token("Goblin 1", "g1", Vector2(800, 800)), _token("Goblin 2", "g2", Vector2(900, 800))]
	d1["regions"] = [_region("r1", Rect2(700, 700, 400, 300))]
	var w := Model.wall("solid")
	w["id"] = "w1"
	w["points"] = [[100.0, 100.0], [100.0, 900.0]]
	var door := Model.wall("door")
	door["id"] = "d1"
	door["points"] = [[500.0, 100.0], [600.0, 100.0]]
	d1["walls"] = [w, door]
	m1 = str(Library.create_item("map", "Camp", {"doc": d1})["id"])
	# m2: a tower with two levels
	var d2 := Model.map("Tower", 1000, 1000)
	MapLevels.migrate(d2)
	d2["tokens"] = [_token("Guard", "tg", Vector2(200, 200))]
	MapLevels.add(d2, "Top")
	var top := str(MapLevels.ids(d2)[1])
	(MapLevels.data_of(d2, top)["tokens"] as Array).append(_token("Wizard", "tw", Vector2(500, 500), "npc"))
	(MapLevels.data_of(d2, top)["regions"] as Array).append(_region("rt", Rect2(400, 400, 200, 200)))
	m2 = str(Library.create_item("map", "Tower", {"doc": d2})["id"])
	# m3: tokens, no scene
	var d3 := Model.map("Unused", 1000, 1000)
	d3["tokens"] = [_token("Party", "mk3", Vector2(150, 150), "marker"), _token("Rat", "rat", Vector2(400, 400))]
	m3 = str(Library.create_item("map", "Unused", {"doc": d3})["id"])
	# m4: a cellar without tokens
	var d4 := Model.map("Cellar", 1000, 1000)
	var w4 := Model.wall("solid")
	w4["id"] = "w4"
	w4["points"] = [[0.0, 0.0], [0.0, 500.0]]
	d4["walls"] = [w4]
	m4 = str(Library.create_item("map", "Cellar", {"doc": d4})["id"])
	Library.flush()
	c = Campaigns.create_campaign("Migration")
	se = Campaigns.create_session(str(c["id"]), "One")
	s1 = _scene("Camp – no overlay", m1)
	s2 = _scene("Camp – changed", m1)
	_overlay(Campaigns.scene_dir(s2), m1, func(d: Dictionary) -> void:
		_find(d["tokens"], "g1")["pos"] = [1000.0, 1000.0]
		(d["regions"] as Array).clear()
		(d["tokens"] as Array).append(_token("Bandit", "b1", Vector2(1200, 300)))
		_find(d["walls"], "w1")["points"] = [[150.0, 100.0], [150.0, 900.0]]
		_find(d["walls"], "d1")["door_state"] = Model.DOOR_LOCKED)
	s3 = _scene("Camp – start point", m1)
	s3["start_points"] = [Model.start_point(Vector2(50, 50))]
	Campaigns.save_scene(s3)
	s4 = _scene("Tower", m2)
	s6 = _scene("Cellar", m4)
	_overlay(Campaigns.scene_dir(s6), m4, func(d: Dictionary) -> void:
		_find(d["walls"], "w4")["points"] = [[10.0, 0.0], [10.0, 500.0]])
	_overlay(MapOverlay.park_dir(Campaigns.scene_dir(s6), m1), m1, func(d: Dictionary) -> void:
		_find(d["tokens"], "g2")["pos"] = [50.0, 60.0])
	# m5: orcs; no scene uses it now — s7 (on the cellar) keeps a parked overlay of it: o1 moved, o2 removed
	var d5 := Model.map("Orcs", 1000, 1000)
	d5["tokens"] = [_token("Orc 1", "o1", Vector2(100, 100)), _token("Orc 2", "o2", Vector2(200, 100))]
	m5 = str(Library.create_item("map", "Orcs", {"doc": d5})["id"])
	Library.flush()
	s7 = _scene("Cellar with a past", m4)
	_overlay(MapOverlay.park_dir(Campaigns.scene_dir(s7), m5), m5, func(d: Dictionary) -> void:
		_find(d["tokens"], "o1")["pos"] = [700.0, 700.0]
		(d["tokens"] as Array).assign((d["tokens"] as Array).filter(func(t: Dictionary) -> bool: return str(t["id"]) != "o2")))
	# s8: its map is not in the library (deleted, or an unreadable collection) — its overlay changes a token
	s8 = _scene("Lost map", "map_gone")
	Store.ensure_dir(Campaigns.scene_dir(s8))
	MapOverlay.save_file(Campaigns.scene_dir(s8), {"version": MapOverlay.VERSION, "base_id": "map_gone",
		"levels": {"main": {"change": {"tokens": {"t1": {"pos": [5.0, 5.0]}}}, "remove": {"tokens": ["t2"]}}}})

# ---------------------------------------------------------------- A

func _a_camp(r: Dictionary, before: Dictionary) -> void:
	eq(int(r["maps"]), 2, "(A) two map files migrated (%s)" % str(r))
	eq(int(r["start_points"]), 2, "(A) start points: scenes 1 and 2 (scene 3 has one, the tower no marker) (%s)" % str(r))
	var raw := Library.load_doc(m1)
	check((raw["tokens"] as Array).is_empty() and (raw["regions"] as Array).is_empty(), "(A) the map file has no tokens / regions any more")
	check(not _find(raw["walls"], "w1").is_empty() and not _find(raw["walls"], "d1").is_empty(), "(A) the map file keeps its walls")
	for sc: Dictionary in [s1, s2, s3]:
		eq(_setup_of(sc), before[str(sc["id"])], "(A) %s composes the same tokens / regions" % str(sc["title"]))
	# scene 1: an overlay now, the whole setup in add
	var ov1 := MapOverlay.load_file(Campaigns.scene_dir(s1))
	var add1: Dictionary = ov1["levels"]["main"]["add"]
	eq((add1["tokens"] as Array).map(func(t: Dictionary) -> String: return str(t["id"])), ["mk", "g1", "g2"], "(A) scene 1: the tokens are its own (map order)")
	eq((add1["regions"] as Array).size(), 1, "(A) scene 1: the region is its own")
	eq(ov1.get("base_id"), m1, "(A) scene 1: base_id")
	eq(ov1.get("base_sig"), _md5(m1), "(A) scene 1: base_sig = the migrated map file")
	var sp: Array = Campaigns.find_scene(str(s1["id"]))["start_points"]
	check(sp.size() == 1 and MapOverlay.same(sp[0]["pos"], [300.0, 400.0]) and str(sp[0]["level"]) == "main", "(A) scene 1: ★1 at the party marker (%s)" % str(sp))
	var disk: Variant = Store.read_json(Campaigns.scene_dir(s1).path_join("scene.json"))
	check(disk is Dictionary and ((disk as Dictionary).get("start_points", []) as Array).size() == 1, "(A) scene 1: the start point is saved")
	# scene 2: its own changes respected, the old wall move gone, the door state kept
	var ov2 := MapOverlay.load_file(Campaigns.scene_dir(s2))
	var lv2: Dictionary = ov2["levels"]["main"]
	eq(_find(lv2["add"]["tokens"], "g1")["pos"], [1000.0, 1000.0], "(A) scene 2: its moved goblin")
	check(not _find(lv2["add"]["tokens"], "b1").is_empty(), "(A) scene 2: its own bandit")
	check(not (lv2["add"] as Dictionary).has("regions"), "(A) scene 2: the region it removed stays removed")
	check(not (lv2.get("change", {}) as Dictionary).has("tokens") and not lv2.has("remove") and not lv2.has("order"), "(A) scene 2: no token changes / removals / order left")
	eq(lv2["change"]["walls"], {"d1": {"door_state": Model.DOOR_LOCKED}}, "(A) scene 2: only the door state of the map's walls")
	check(SceneRules.is_clean(ov2) and SceneRules.is_clean(ov1), "(A) the overlays follow the rule")
	eq((Campaigns.find_scene(str(s2["id"]))["start_points"] as Array).size(), 1, "(A) scene 2: ★1 too")
	# scene 3 keeps its own start point
	var sp3: Array = Campaigns.find_scene(str(s3["id"]))["start_points"]
	check(sp3.size() == 1 and MapOverlay.same(sp3[0]["pos"], [50.0, 50.0]), "(A) scene 3 keeps its start point (%s)" % str(sp3))

# ---------------------------------------------------------------- B

func _b_levels(before: Dictionary) -> void:
	eq(_setup_of(s4), before[str(s4["id"])], "(B) the tower scene composes the same setup on both levels")
	var raw := Library.load_doc(m2)
	check(not SceneMigration.map_has_setup(raw), "(B) the tower file has no tokens / regions on any level")
	var top := str(MapLevels.ids(MapOverlay.normalize(raw.duplicate(true)))[1])
	var ov := MapOverlay.load_file(Campaigns.scene_dir(s4))
	check(not _find(ov["levels"][top]["add"]["tokens"], "tw").is_empty(), "(B) the wizard is in the top level's add")
	check(not _find(ov["levels"][top]["add"]["regions"], "rt").is_empty(), "(B) the top level's room too")
	check(not _find(ov["levels"]["main"]["add"]["tokens"], "tg").is_empty(), "(B) the guard is in the ground level's add")
	eq((Campaigns.find_scene(str(s4["id"]))["start_points"] as Array).size(), 0, "(B) no marker, no start point")

# ---------------------------------------------------------------- C

func _c_untouched(md5_m3: String) -> void:
	eq(_md5(m3), md5_m3, "(C) a map no scene uses keeps its file")
	check(SceneMigration.map_has_setup(Library.load_doc(m3)), "(C) …and its tokens")
	var pd := MapOverlay.park_dir(Campaigns.scene_dir(s6), m1)
	var pov := MapOverlay.load_file(pd)
	var lv: Dictionary = pov["levels"]["main"]
	eq(_find(lv["add"]["tokens"], "g2")["pos"], [50.0, 60.0], "(C) the parked overlay keeps its moved goblin as its own")
	check(not lv.has("change"), "(C) the parked overlay has no token changes left")
	var ov6 := MapOverlay.load_file(Campaigns.scene_dir(s6))
	check(MapOverlay.is_empty(ov6), "(C) the cellar overlay of only a moved wall is empty now (%s)" % str(ov6))
	check(not FileAccess.file_exists(MapOverlay.path(Campaigns.scene_dir(s6))), "(C) …so its file is gone")

# ---------------------------------------------------------------- D

func _d_backup(r: Dictionary) -> void:
	var dir := str(r["backup"])
	check(not dir.is_empty() and DirAccess.dir_exists_absolute(dir), "(D) a backup folder (%s)" % dir)
	check(dir.get_file().begins_with("scene-editor-") and dir.get_base_dir() == App.ws("backups"), "(D) named backups/scene-editor-<stamp>")
	var rel := func(p: String) -> String: return dir.path_join(p.trim_prefix(App.ws().trim_suffix("/") + "/"))
	var bm1: Variant = Store.read_json(rel.call(Library.doc_path(m1)))
	check(bm1 is Dictionary and ((bm1 as Dictionary).get("tokens", []) as Array).size() == 3, "(D) the camp map file as it was")
	check(FileAccess.file_exists(rel.call(Library.doc_path(m2))), "(D) the tower map file")
	check(not FileAccess.file_exists(rel.call(Library.doc_path(m3))), "(D) the untouched map is not copied")
	var bov2: Variant = Store.read_json(rel.call(MapOverlay.path(Campaigns.scene_dir(s2))))
	check(bov2 is Dictionary and (((bov2 as Dictionary)["levels"]["main"] as Dictionary).get("change", {}) as Dictionary).has("tokens"), "(D) scene 2's old overlay")
	check(FileAccess.file_exists(rel.call(MapOverlay.path(Campaigns.scene_dir(s6)))), "(D) the cellar overlay before filtering")
	check(FileAccess.file_exists(rel.call(Campaigns.scene_dir(s1).path_join("scene.json"))), "(D) scene 1's record before its start point")

# ---------------------------------------------------------------- E

func _e_idempotent() -> void:
	var sums := {}
	for id: String in [m1, m2, m3, m4]:
		sums[id] = _md5(id)
	for sc: Dictionary in [s1, s2, s3, s4]:
		sums[str(sc["id"])] = FileAccess.get_md5(MapOverlay.path(Campaigns.scene_dir(sc)))
	var r := SceneMigration.run()
	eq([int(r["maps"]), int(r["scenes"]), int(r["overlays"]), int(r["start_points"]), str(r["backup"])], [0, 0, 0, 0, ""], "(E) a second run does nothing")
	for id: String in [m1, m2, m3, m4]:
		eq(_md5(id), sums[id], "(E) map file %s unchanged" % id)
	for sc: Dictionary in [s1, s2, s3, s4]:
		eq(FileAccess.get_md5(MapOverlay.path(Campaigns.scene_dir(sc))), sums[str(sc["id"])], "(E) overlay of %s unchanged" % str(sc["title"]))
	App.set_setting(SceneMigration.SETTING, {})
	var once := SceneMigration.run_once()
	check(once.has("maps"), "(E) run_once runs in a workspace not done yet")
	check((App.get_setting(SceneMigration.SETTING, {}) as Dictionary).has(App.ws()), "(E) …and remembers the workspace")
	eq(SceneMigration.run_once(), {}, "(E) run_once: the second time nothing")

# ---------------------------------------------------------------- F

func _f_adopt() -> void:
	# an unsaved scene record made from the unused map (the "Create a scene from this map" path)
	var sc := Model.scene(str(c["id"]), str(se["id"]), "Rat hole")
	sc["map_id"] = m3
	Store.ensure_dir(Campaigns.scene_dir(sc))
	var r := SceneMigration.adopt_map_for_new_scene(sc)
	eq([int(r["tokens"]), int(r["regions"]), int(r["scenes"])], [2, 0, 1], "(F) adopt: 2 tokens into 1 scene (%s)" % str(r))
	check(not SceneMigration.map_has_setup(Library.load_doc(m3)), "(F) the map file lost them")
	var ov := MapOverlay.load_file(Campaigns.scene_dir(sc))
	check(not _find(ov["levels"]["main"]["add"]["tokens"], "rat").is_empty(), "(F) the new scene has the rat")
	check((sc["start_points"] as Array).size() == 1 and MapOverlay.same(sc["start_points"][0]["pos"], [150.0, 150.0]), "(F) ★1 on the unsaved record at the marker")
	check(not str(r["backup"]).is_empty() and DirAccess.dir_exists_absolute(str(r["backup"])), "(F) a backup was made first")
	Campaigns.save_scene(sc)
	eq(SceneMigration.adopt_map_for_new_scene(sc)["tokens"], 0, "(F) adopting again moves nothing")
	# a map without tokens: nothing happens
	eq(SceneMigration.adopt_map_for_new_scene({"map_id": m4})["scenes"], 0, "(F) a map without tokens: nothing")
	eq(SceneMigration.adopt_map_for_new_scene({"map_id": ""})["scenes"], 0, "(F) no map: nothing")

# ---------------------------------------------------------------- G

func _g_mentions() -> void:
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var page := Wiki.new_page(wid, "npc", "Mira Ferrywoman")
	var npc_id := str(Wiki.field(page, "dmc_npc"))
	check(not npc_id.is_empty(), "(G) fixture: the NPC page has its NPC")
	var sc := Campaigns.find_scene(str(s2["id"]))
	sc["npc_ids"] = [npc_id]
	Campaigns.save_scene(sc)
	var hits: Array = WikiText.mentions(Notes.get_note(str(page["id"]))).filter(func(e: Dictionary) -> bool: return str(e["kind"]) == "scene")
	eq(hits.map(func(e: Dictionary) -> String: return str(e["id"])), [str(s2["id"])], "(G) the scene the NPC is placed in")
	check(hits.size() == 1 and bool(hits[0].get("placed", false)) and str(hits[0]["args"]["scene_id"]) == str(s2["id"]), "(G) …marked placed, with the scene's args")
	sc["npc_ids"] = []
	Campaigns.save_scene(sc)
	check(WikiText.mentions(Notes.get_note(str(page["id"]))).all(func(e: Dictionary) -> bool: return str(e["kind"]) != "scene"), "(G) not placed any more: not listed")

# ---------------------------------------------------------------- H

func _h_review(r0: Dictionary) -> void:
	# a parked overlay of a map no scene uses (m5 still has its orcs) is left for later; a map not in the library, too
	eq(_md5(m5) != "", true, "(H) fixture: m5 exists")
	check(SceneMigration.map_has_setup(Library.load_doc(m5)), "(H) the unused map m5 keeps its tokens")
	eq(FileAccess.get_md5(MapOverlay.path(MapOverlay.park_dir(Campaigns.scene_dir(s7), m5))), _md5_parked, "(H) the overlay parked for m5 is unchanged (its token changes are kept)")
	eq(FileAccess.get_md5(MapOverlay.path(Campaigns.scene_dir(s8))), _md5_unknown, "(H) the overlay of a map the library does not know is unchanged")
	check(int(r0.get("skipped", 0)) >= 2 and int(r0.get("unresolved", 0)) == 0, "(H) both counted as skipped, none unresolved (%s)" % str(r0))
	# the scene goes back to m5: its start setup is what its overlay said (o1 moved, o2 gone)
	var sc7 := Campaigns.find_scene(str(s7["id"]))
	sc7["map_id"] = m5
	Campaigns.save_scene(sc7)
	var ra := SceneMigration.adopt_map_for_new_scene(sc7)
	eq(int(ra["scenes"]), 1, "(H) adopting m5 writes the scene's setup")
	var set7 := _setup_of(sc7)
	var toks7: Dictionary = (set7.get("main", {}) as Dictionary).get("tokens", {})
	check(not toks7.has("o2"), "(H) the orc the scene had removed stays removed (%s)" % str(toks7.keys()))
	eq(toks7.get("o1"), [700.0, 700.0], "(H) the orc the scene had moved stands where it was moved to")
	var ov7 := MapOverlay.load_file(Campaigns.scene_dir(sc7))
	check(SceneRules.is_clean(ov7), "(H) the adopted overlay keeps only what the rule allows")
	# setup_from: a map file restored from the backup — a second pass keeps the scene's own removals
	var ov2 := MapOverlay.load_file(Campaigns.scene_dir(s2))
	var mark := SceneMigration.setup_mark(ov2, m1)
	check(not mark.is_empty() and (mark["regions"] as Array).has("r1") and (mark["tokens"] as Array).has("g2"), "(H) the overlay remembers what came from the map (%s)" % str(mark))
	var before2 := _setup_of(s2)
	var bk_copy := str(r0["backup"]).path_join(Library.doc_path(m1).trim_prefix(App.ws().trim_suffix("/") + "/"))
	check(FileAccess.file_exists(bk_copy), "(H) fixture: the backup copy of the map file")
	Store.copy_file(bk_copy, Library.doc_path(m1))
	check(SceneMigration.map_has_setup(Library.load_doc(m1)), "(H) the map file holds its tokens again (restored)")
	SceneMigration.migrate_map(m1, [], {"dir": ""})
	var after2 := _setup_of(s2)
	check(not ((after2.get("main", {}) as Dictionary).get("regions", {}) as Dictionary).has("r1"), "(H) the area the scene had removed does not come back")
	eq(after2, before2, "(H) the scene's setup is the same after the second pass")
	# run_once before the library index is there: it waits for Library.loaded, then runs and remembers the workspace
	App.set_setting(SceneMigration.SETTING, {})
	Library.set("_loaded", false)
	eq(SceneMigration.run_once(), {}, "(H) run_once waits while the library loads")
	check(not (App.get_setting(SceneMigration.SETTING, {}) as Dictionary).has(App.ws()), "(H) …and does not remember the workspace yet")
	Library.set("_loaded", true)
	Library.loaded.emit()
	check((App.get_setting(SceneMigration.SETTING, {}) as Dictionary).has(App.ws()), "(H) Library.loaded: it ran and remembers the workspace")
