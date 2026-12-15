extends Node
## wave 12 (KEY overlay): MapOverlay — pure, headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/overlay_test.gd
## A  apply(base, diff(base, edited)) == edited on EVERY level (adds, changes, removals, order, sections, level entry,
##    shared fog / frames), also after a JSON round trip; switching the active level alone is no change
## B  add / change / remove / restore: an item put back to the map's values leaves no trace; null patches erase keys
## C  orphans: changes of items / levels the map file no longer has are listed and skipped; a removal of an item that
##    is gone anyway is not listed
## D  N2: a map change flows through to a field the scene did not touch
## E  N2: a field the scene changed wins over a later map change
## F  link repair: a scene item attached to a map item that is gone is detached; an item on a missing sub-layer goes to
##    its kind's default one; a missing group is cleared; rings cut
## G  old scenes: no overlay file = the map unchanged; an empty overlay writes no file (and removes an old one)
## H  order hints: a scene reorder survives; a NEW map item keeps its slot
## I  rasters: a painted mask in the scene folder becomes `rasters` (not a `file` patch); apply points at it while the
##    file exists, else the map's own mask shows
## J  stamp_ids: id-less items (old pictures, map sounds) get ids once; normalize is idempotent and level-switch safe
## K  origin / index / removed / restore_index / counts
## L  overlay-fix: the scene's map is switched — compose(base, dir, map_id) never applies an overlay made for ANOTHER
##    map file (base_id); park() moves it (+ its rasters / prep fog) to map_overlays/<id>/ and brings it back with that
##    map; a legacy overlay without base_id is trusted

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(MapOverlay.same(a, b), "%s (got %s, want %s)" % [msg, str(a), str(b)])


func run() -> void:
	_a_roundtrip()
	_b_restore()
	_c_orphans()
	_d_e_flow()
	_f_links()
	_g_old()
	_h_order()
	_i_rasters()
	_j_stamp()
	_k_inspect()
	_l_switched_map()
	print("overlay_test: %d failures" % failures)

# ---------------------------------------------------------------- fixtures

func _wall(x: float, id: String) -> Dictionary:
	var w := Model.wall()
	w["id"] = id
	w["points"] = [[x, 0.0], [x, 300.0]]
	return w


func _obj(id: String, pos: Vector2) -> Dictionary:
	var o := Model.map_object("asset-" + id)
	o["id"] = id
	o["pos"] = Store.arr(pos)
	return o


func _light(id: String, pos: Vector2) -> Dictionary:
	var l := Model.light()
	l["id"] = id
	l["pos"] = Store.arr(pos)
	return l


## Two levels: "main" (active) with walls / objects / a light / a token, "up" with a wall and its own grid.
func _base() -> Dictionary:
	var d := Model.map("Camp", 2000, 1500)
	MapOverlay.normalize(d)
	d["walls"] = [_wall(100, "w1"), _wall(200, "w2")]
	d["objects"] = [_obj("o1", Vector2(50, 50)), _obj("o2", Vector2(150, 50)), _obj("o3", Vector2(250, 50))]
	d["lights"] = [_light("l1", Vector2(300, 300)), _light("l2", Vector2(500, 300))]
	var t := Model.token("Guard")
	t["id"] = "t1"
	t["pos"] = [400.0, 400.0]
	d["tokens"] = [t]
	var up := MapLevels.add(d, "Tower")
	up["id"] = "up"
	var ud: Dictionary = up["data"]
	ud["walls"] = [_wall(900, "uw1")]
	ud["grid"] = (d["grid"] as Dictionary).duplicate(true)
	(ud["grid"] as Dictionary)["px"] = 70.0
	MapOverlay.normalize(d)
	return d


func _composed_eq(base: Dictionary, edited: Dictionary, msg: String) -> Dictionary:
	var ov := MapOverlay.diff(base, edited)
	var out := MapOverlay.apply(base, ov)
	check(MapOverlay.same_content(out, edited), msg + ": apply(diff) == edited")
	# per level, exactly
	for lid in MapLevels.ids(edited):
		var a := MapLevels.data_of(out, lid)
		var b := MapLevels.data_of(edited, lid)
		for key in MapLevels.LEVEL_KEYS:
			check(MapOverlay.same(a.get(key), b.get(key)), "%s: level %s key %s identical" % [msg, lid, key])
	return ov

# ---------------------------------------------------------------- A

func _a_roundtrip() -> void:
	var base := _base()
	var e := base.duplicate(true)
	# nothing changed → empty overlay; switching the active level alone is not a change
	check(MapOverlay.is_empty(MapOverlay.diff(base, e)), "(A) unchanged → empty overlay")
	MapLevels.switch(e, "up")
	check(MapOverlay.is_empty(MapOverlay.diff(base, e)), "(A) active level switched → still empty")
	MapLevels.switch(e, "main")
	# edits on the active level
	(e["walls"] as Array).append(_wall(700, "w_new"))
	((e["objects"] as Array)[1] as Dictionary)["pos"] = [999.0, 888.0]
	((e["objects"] as Array)[0] as Dictionary).erase("label")
	(e["lights"] as Array).remove_at(0)
	(e["environment"] as Dictionary)["darkness"] = 0.7
	(e["fog"] as Dictionary)["explored_alpha"] = 0.3
	MapLayers.set_frame_setting(e, "prop", "visible", false)
	# edits on the inactive level (through its data)
	var ud := MapLevels.data_of(e, "up")
	(ud["walls"] as Array).append(_wall(950, "uw2"))
	(ud["grid"] as Dictionary)["px"] = 80.0
	(MapLevels.find(e, "up") as Dictionary)["name"] = "Watch tower"
	# the scene's view is on the upper level when it saves
	MapLevels.switch(e, "up")
	var ov := _composed_eq(base, e, "(A)")
	var lv: Dictionary = (ov.get("levels", {}) as Dictionary).get("main", {})
	eq(((lv.get("add", {}) as Dictionary).get("walls", []) as Array).size(), 1, "(A) one wall added on main")
	check(((lv.get("change", {}) as Dictionary).get("objects", {}) as Dictionary).has("o2"), "(A) o2 changed")
	check(((lv.get("change", {}) as Dictionary).get("objects", {}) as Dictionary).get("o1", {}).has("label") and ((lv["change"] as Dictionary)["objects"]["o1"] as Dictionary)["label"] == null, "(A) an erased key is a null patch")
	eq((lv.get("remove", {}) as Dictionary).get("lights", []), ["l1"], "(A) l1 removed")
	check(not lv.has("order"), "(A) no order hint without a reorder")
	eq(((ov["sections"] as Dictionary)["up"] as Dictionary)["grid"], {"px": 80.0}, "(A) the inactive level's grid patch")
	eq(((ov["sections"] as Dictionary)["up"] as Dictionary)["level"], {"name": "Watch tower"}, "(A) level entry patch")
	eq(((ov["shared"] as Dictionary)["fog"] as Dictionary), {"explored_alpha": 0.3}, "(A) shared fog patch")
	check((ov["shared"] as Dictionary).has("frames"), "(A) shared frames patch")
	check(not (ov as Dictionary).has("size") and not str(ov).contains("active_level"), "(A) size / active level never recorded")
	# JSON round trip (ints become floats, keys strings)
	var parsed: Variant = JSON.parse_string(JSON.stringify(ov))
	check(parsed is Dictionary and MapOverlay.same_content(MapOverlay.apply(base, parsed), e), "(A) apply after a JSON round trip")
	# the base is never changed by apply / diff
	var b2 := _base()
	MapOverlay.apply(base, ov)
	check(MapOverlay.same_content(base, b2), "(A) apply leaves the base untouched")

# ---------------------------------------------------------------- B

func _b_restore() -> void:
	var base := _base()
	var e := base.duplicate(true)
	var o: Dictionary = (e["objects"] as Array)[2]
	o["rotation"] = 45.0
	o["gm_note"] = "burnt"
	var ov := MapOverlay.diff(base, e)
	eq(MapOverlay.counts(ov)["changed"], 1, "(B) one changed item")
	# back to the map's version: the item equals the base again → no trace
	o["rotation"] = 0.0
	o["gm_note"] = ((base["objects"] as Array)[2] as Dictionary).get("gm_note", "")
	if not ((base["objects"] as Array)[2] as Dictionary).has("gm_note"):
		o.erase("gm_note")
	check(MapOverlay.is_empty(MapOverlay.diff(base, e)), "(B) restored item → empty overlay")
	# removed then restored at its old index
	var removed: Dictionary = (e["walls"] as Array)[0]
	(e["walls"] as Array).remove_at(0)
	eq(MapOverlay.removed(base, e).size(), 1, "(B) removed() lists the wall")
	var at := MapOverlay.restore_index(base["walls"], e["walls"], "w1")
	eq(at, 0, "(B) w1 goes back to the front")
	(e["walls"] as Array).insert(at, removed)
	check(MapOverlay.is_empty(MapOverlay.diff(base, e)), "(B) restored wall → empty overlay (no order hint)")
	# restore_index after a predecessor
	(e["objects"] as Array).remove_at(1)
	eq(MapOverlay.restore_index(base["objects"], e["objects"], "o2"), 1, "(B) o2 goes back after o1")

# ---------------------------------------------------------------- C

func _c_orphans() -> void:
	var base := _base()
	var e := base.duplicate(true)
	((e["objects"] as Array)[0] as Dictionary)["pos"] = [1.0, 2.0]
	(e["lights"] as Array).remove_at(1)        # l2 removed by the scene
	(MapLevels.data_of(e, "up")["walls"] as Array)[0]["preset"] = "window"
	var ov := MapOverlay.diff(base, e)
	# the map file later: o1 deleted, l2 deleted, level "up" deleted
	var b2 := base.duplicate(true)
	(b2["objects"] as Array).remove_at(0)
	(b2["lights"] as Array).remove_at(1)
	MapLevels.remove(b2, "up")
	var orph := MapOverlay.orphans(b2, ov)
	var whats := orph.map(func(o: Dictionary) -> String: return "%s:%s" % [o["what"], o["id"] if str(o["what"]) == "change" else o["level"]])
	check(whats.has("change:o1"), "(C) the change of a deleted map item is an orphan (%s)" % str(whats))
	check(whats.has("level:up"), "(C) changes on a deleted level are orphans")
	check(not whats.any(func(w: String) -> bool: return w.ends_with("l2")), "(C) removing an item that is gone anyway is not listed")
	var out := MapOverlay.apply(b2, ov)
	check(MapView.ALL_ARRAYS.size() > 0 and (out["objects"] as Array).all(func(o: Dictionary) -> bool: return str(o["id"]) != "o1"), "(C) the orphan change does not bring o1 back")
	# the next save drops orphans: diff of the composed doc
	var ov2 := MapOverlay.diff(b2, out)
	check(MapOverlay.orphans(b2, ov2).is_empty(), "(C) re-diffing drops the orphans")

# ---------------------------------------------------------------- D / E

func _d_e_flow() -> void:
	var base := _base()
	var e := base.duplicate(true)
	((e["objects"] as Array)[1] as Dictionary)["pos"] = [600.0, 600.0]
	var ov := MapOverlay.diff(base, e)
	var b2 := base.duplicate(true)
	((b2["objects"] as Array)[1] as Dictionary)["rotation"] = 90.0       # untouched by the scene → flows through
	((b2["walls"] as Array)[0] as Dictionary)["points"] = [[111.0, 0.0], [111.0, 300.0]]
	(b2["walls"] as Array).append(_wall(1500, "w_map_new"))            # a new map item reaches the scene
	var out := MapOverlay.apply(b2, ov)
	var o2: Dictionary = (out["objects"] as Array)[1]
	eq(o2["rotation"], 90.0, "(D) a map change of an untouched field flows through")
	eq(o2["pos"], [600.0, 600.0], "(D) the scene's own field stays")
	eq(((out["walls"] as Array)[0] as Dictionary)["points"], [[111.0, 0.0], [111.0, 300.0]], "(D) an untouched item follows the map")
	check((out["walls"] as Array).any(func(w: Dictionary) -> bool: return str(w["id"]) == "w_map_new"), "(D) a new map item appears in the scene")
	# E: the map also moves o2 → the scene's position wins
	((b2["objects"] as Array)[1] as Dictionary)["pos"] = [10.0, 10.0]
	out = MapOverlay.apply(b2, ov)
	eq(((out["objects"] as Array)[1] as Dictionary)["pos"], [600.0, 600.0], "(E) the scene-changed field wins")
	eq(((out["objects"] as Array)[1] as Dictionary)["rotation"], 90.0, "(E) other fields still follow")
	# sections too: the scene's darkness wins, the map's ambient flows
	var e2 := base.duplicate(true)
	(e2["environment"] as Dictionary)["darkness"] = 0.5
	var ov2 := MapOverlay.diff(base, e2)
	var b3 := base.duplicate(true)
	(b3["environment"] as Dictionary)["darkness"] = 0.9
	(b3["environment"] as Dictionary)["ambient"] = "#ff0000"
	var o3 := MapOverlay.apply(b3, ov2)
	eq((o3["environment"] as Dictionary)["darkness"], 0.5, "(E) section field: the scene wins")
	eq((o3["environment"] as Dictionary)["ambient"], "#ff0000", "(D) section field: the map flows through")

# ---------------------------------------------------------------- F

func _f_links() -> void:
	var base := _base()
	var g := Model.map_group("Tents")
	g["id"] = "g1"
	(base["groups"] as Array).append(g)
	(base["layers"] as Array).append(Model.sublayer("decor", "Decor", "prop"))
	var e := base.duplicate(true)
	var torch := _obj("torch", Vector2(400, 380))
	MapAttach.attach((e["tokens"] as Array) + (e["objects"] as Array) + [torch], torch, (e["tokens"] as Array)[0], MapAttach.ATTACH)
	torch["layer"] = "decor"
	torch["group"] = "g1"
	(e["objects"] as Array).append(torch)
	check(MapAttach.is_attached(torch), "(F) fixture: the torch is attached to the guard")
	var ov := MapOverlay.diff(base, e)
	# the map file later: the guard, the sub-layer and the group are gone
	var b2 := base.duplicate(true)
	(b2["tokens"] as Array).clear()
	(b2["layers"] as Array).assign((b2["layers"] as Array).filter(func(l: Dictionary) -> bool: return str(l["id"]) != "decor"))
	(b2["groups"] as Array).clear()
	var out := MapOverlay.apply(b2, ov)
	var t2: Dictionary = {}
	for o: Dictionary in out["objects"]:
		if str(o["id"]) == "torch":
			t2 = o
	check(not t2.is_empty(), "(F) the scene's torch is there")
	check(not MapAttach.is_attached(t2), "(F) the link to the gone guard is cut")
	check(str(t2.get("layer", "")) != "decor" and not str(t2.get("layer", "")).is_empty(), "(F) the torch moved to an existing sub-layer (%s)" % str(t2.get("layer", "")))
	eq(str(t2.get("group", "")), "", "(F) the missing group is cleared")
	# a ring is cut
	var d := {"tokens": [], "objects": [_obj("a", Vector2.ZERO), _obj("b", Vector2.ZERO)], "layers": [], "groups": []}
	d["objects"][0]["attached_to"] = "b"
	d["objects"][1]["attached_to"] = "a"
	check(MapOverlay.repair_links(d) >= 1, "(F) a ring is cut")

# ---------------------------------------------------------------- G

func _g_old() -> void:
	var base := _base()
	var dir := App.cache_dir("overlay_test").path_join("scene_g")
	Store.ensure_dir(dir)
	check(MapOverlay.load_file(dir).is_empty(), "(G) a scene without overlay → {}")
	check(MapOverlay.same_content(MapOverlay.apply(base, {}), base), "(G) no overlay → the map unchanged")
	var e := base.duplicate(true)
	(e["walls"] as Array).append(_wall(10, "wx"))
	var ov := MapOverlay.diff(base, e, {"base_id": "m1", "base_sig": "abc"})
	check(MapOverlay.save_file(dir, ov), "(G) overlay written")
	var back := MapOverlay.load_file(dir)
	eq(str(back.get("base_id", "")), "m1", "(G) base_id kept")
	check(MapOverlay.same_content(MapOverlay.apply(base, back), e), "(G) reload reproduces the scene")
	check(MapOverlay.save_file(dir, MapOverlay.diff(base, base.duplicate(true))), "(G) empty overlay saved")
	check(not FileAccess.file_exists(MapOverlay.path(dir)), "(G) an empty overlay removes the file")

# ---------------------------------------------------------------- H

func _h_order() -> void:
	var base := _base()
	var e := base.duplicate(true)
	var objs: Array = e["objects"]
	var top: Variant = objs.pop_front()          # o1 to the top (end of the array)
	objs.append(top)
	var ov := _composed_eq(base, e, "(H)")
	check((((ov["levels"] as Dictionary)["main"] as Dictionary).get("order", {}) as Dictionary).has("objects"), "(H) order hint written")
	var b2 := base.duplicate(true)
	(b2["objects"] as Array).insert(1, _obj("o_new", Vector2(5, 5)))
	var out := MapOverlay.apply(b2, ov)
	var ids: Array = (out["objects"] as Array).map(func(o: Dictionary) -> String: return str(o["id"]))
	eq(ids, ["o2", "o_new", "o3", "o1"], "(H) the scene order kept, the new map item keeps its slot")

# ---------------------------------------------------------------- I

func _i_rasters() -> void:
	var base := _base()
	var dir := App.cache_dir("overlay_test").path_join("scene_i")
	Store.ensure_dir(dir)
	(base["terrain"] as Dictionary)["enabled"] = true
	(base["terrain"] as Dictionary)["file"] = "library/maps/docs/m1.terrain.png"
	var e := base.duplicate(true)
	var own := dir.path_join("map_terrain.png")
	(e["terrain"] as Dictionary)["file"] = MapMaskLayer.relative_path(own)
	(e["terrain"] as Dictionary)["blend"] = 0.9
	var ov := MapOverlay.diff(base, e, {"scene_dir": dir})
	eq(ov.get("rasters", {}), {"terrain:main": "map_terrain.png"}, "(I) the scene's mask becomes a raster entry")
	eq(((ov["sections"] as Dictionary)["main"] as Dictionary)["terrain"], {"blend": 0.9}, "(I) no file patch, other fields patched")
	# the file does not exist yet → the map's own mask
	var out := MapOverlay.apply(base, ov, {"scene_dir": dir})
	eq(str((out["terrain"] as Dictionary)["file"]), "library/maps/docs/m1.terrain.png", "(I) missing scene file → the map's mask")
	var img := Image.create(4, 4, false, Image.FORMAT_RGB8)
	img.save_png(own)
	out = MapOverlay.apply(base, ov, {"scene_dir": dir})
	eq(str((out["terrain"] as Dictionary)["file"]), MapMaskLayer.relative_path(own), "(I) the scene's own mask")
	check(MapOverlay.is_empty(MapOverlay.diff(MapOverlay.apply(base, {}), MapOverlay.apply(base, {}), {"scene_dir": dir})), "(I) nothing else")
	# a duplicated scene folder resolves its own copy (names are relative to the scene folder)
	var dir2 := App.cache_dir("overlay_test").path_join("scene_i_copy")
	Store.ensure_dir(dir2)
	img.save_png(dir2.path_join("map_terrain.png"))
	out = MapOverlay.apply(base, ov, {"scene_dir": dir2})
	eq(str((out["terrain"] as Dictionary)["file"]), MapMaskLayer.relative_path(dir2.path_join("map_terrain.png")), "(I) a copied scene uses its own copy")
	var ovf := MapOverlay.diff(base, base.duplicate(true), {"prep_fog": MapOverlay.PREP_FOG})
	check(not MapOverlay.is_empty(ovf) and str(ovf["prep_fog"]) == MapOverlay.PREP_FOG, "(I) prep fog flag kept")

# ---------------------------------------------------------------- J

func _j_stamp() -> void:
	var raw := Model.map("Old", 1000, 800)
	raw.erase("levels")
	raw.erase("active_level")
	var img := Model.map_image("pic")
	img.erase("id")
	raw["images"] = [img]
	raw["map_sounds"] = [{"asset_id": "snd"}]
	var w := _wall(5, "")
	w.erase("id")
	raw["walls"] = [w]
	eq(MapOverlay.stamp_ids(raw), 3, "(J) three id-less items stamped")
	eq(MapOverlay.stamp_ids(raw), 0, "(J) stamping again does nothing")
	var a := MapOverlay.normalize(raw.duplicate(true))
	var b := MapOverlay.normalize(raw.duplicate(true))
	check(MapOverlay.is_empty(MapOverlay.diff(a, b)), "(J) normalize is deterministic after stamping (map sounds keep their ids)")
	MapOverlay.normalize(a)
	check(MapOverlay.is_empty(MapOverlay.diff(b, a)), "(J) normalize is idempotent")
	eq(MapOverlay.kind_of("walls"), "wall", "(J) kind_of")
	eq(MapOverlay.kind_of("map_sounds"), "map_sound", "(J) kind_of extra")
	eq(MapOverlay.key_of("layer"), "layers", "(J) key_of extra")

# ---------------------------------------------------------------- K

func _k_inspect() -> void:
	var base := _base()
	var idx := MapOverlay.index(base)
	var e := base.duplicate(true)
	((e["objects"] as Array)[0] as Dictionary)["pos"] = [3.0, 3.0]
	var nw := _wall(77, "w77")
	(e["walls"] as Array).append(nw)
	eq(MapOverlay.origin(idx, "main", "objects", (e["objects"] as Array)[0]), "changed", "(K) changed")
	eq(MapOverlay.origin(idx, "main", "objects", (e["objects"] as Array)[1]), "map", "(K) map")
	eq(MapOverlay.origin(idx, "main", "walls", nw), "scene", "(K) scene")
	check(not MapOverlay.base_item(idx, "main", "objects", "o1").is_empty(), "(K) base_item")
	var c := MapOverlay.counts(MapOverlay.diff(base, e))
	eq([c["added"], c["changed"], c["removed"]], [1, 1, 0], "(K) counts")
	check(MapOverlay.same(1, 1.0) and not MapOverlay.same(1, 1.5) and MapOverlay.same([1, 2], [1.0, 2.0]) and not MapOverlay.same(null, 0), "(K) same()")

# ---------------------------------------------------------------- L

func _l_switched_map() -> void:
	var root := App.cache_dir("overlay_test").path_join("scene_l")
	Store.ensure_dir(root)
	var base_a := _base()
	var base_b := MapOverlay.normalize(Model.map("B", 1200, 900))
	var e := base_a.duplicate(true)
	(e["walls"] as Array).append(_wall(10, "only_on_a"))
	(e["environment"] as Dictionary)["background"] = "#ff0000"
	check(MapOverlay.save_file(root, MapOverlay.diff(base_a, e, {"base_id": "map_a"})), "(L) A's overlay written")
	var img := Image.create(4, 4, false, Image.FORMAT_RGB8)
	img.save_png(root.path_join("map_terrain.png"))
	img.save_png(root.path_join(MapOverlay.PREP_FOG))
	img.save_png(root.path_join("prep_fog.up.png"))
	img.save_png(root.path_join("fog.png"))   # Play's runtime fog is not the overlay's
	# compose on ANOTHER map: nothing of A's
	var c := MapOverlay.compose(Model.map("B", 1200, 900), root, "map_b")
	eq((c["doc"] as Dictionary)["walls"], [], "(L) A's wall is not applied on B")
	eq(str(((c["doc"] as Dictionary)["environment"] as Dictionary)["background"]), str((base_b["environment"] as Dictionary)["background"]), "(L) A's background is not applied on B")
	check((c["overlay"] as Dictionary).is_empty() and str(c["dir"]).is_empty(), "(L) no overlay for B")
	# compose on A (map id given): A's overlay
	c = MapOverlay.compose(_base(), root, "map_a")
	check(((c["doc"] as Dictionary)["walls"] as Array).any(func(w: Dictionary) -> bool: return str(w["id"]) == "only_on_a"), "(L) A's overlay on A")
	eq(str(c["dir"]), root, "(L) A's overlay is the scene folder's")
	# park for B: A's files move aside, Play's own files stay
	var pk := MapOverlay.park(root, "map_b")
	eq(str(pk["parked"]), "map_a", "(L) A's overlay parked")
	check(not bool(pk["restored"]), "(L) nothing of B to restore")
	var pa := MapOverlay.park_dir(root, "map_a")
	check(FileAccess.file_exists(MapOverlay.path(pa)) and FileAccess.file_exists(pa.path_join("map_terrain.png")) and FileAccess.file_exists(pa.path_join(MapOverlay.PREP_FOG)) and FileAccess.file_exists(pa.path_join("prep_fog.up.png")), "(L) overlay, raster and prep fog of every level parked")
	check(not FileAccess.file_exists(MapOverlay.path(root)) and not FileAccess.file_exists(root.path_join("map_terrain.png")) and not FileAccess.file_exists(root.path_join(MapOverlay.PREP_FOG)), "(L) the scene folder is free for B")
	check(FileAccess.file_exists(root.path_join("fog.png")), "(L) Play's runtime fog stays")
	# A's overlay is still found for A while the scene is on B (Play of a scene switched back without the editor)
	var eb := base_b.duplicate(true)
	(eb["walls"] as Array).append(_wall(20, "only_on_b"))
	check(MapOverlay.save_file(root, MapOverlay.diff(base_b, eb, {"base_id": "map_b"})), "(L) B's overlay written")
	c = MapOverlay.compose(_base(), root, "map_a")
	eq(str(c["dir"]), pa, "(L) the parked folder holds A's overlay")
	var ids: Array = ((c["doc"] as Dictionary)["walls"] as Array).map(func(w: Dictionary) -> String: return str(w["id"]))
	check(ids.has("only_on_a") and not ids.has("only_on_b"), "(L) A composed from its parked overlay (%s)" % str(ids))
	# switch back to A: B parks, A returns
	pk = MapOverlay.park(root, "map_a")
	check(str(pk["parked"]) == "map_b" and bool(pk["restored"]), "(L) B parked, A restored")
	eq(MapOverlay.base_of(root), "map_a", "(L) the scene folder holds A's overlay again")
	check(FileAccess.file_exists(root.path_join("map_terrain.png")) and FileAccess.file_exists(root.path_join("prep_fog.up.png")), "(L) A's raster and fog are back")
	check(not DirAccess.dir_exists_absolute(pa), "(L) A's parked folder is gone")
	check(FileAccess.file_exists(MapOverlay.path(MapOverlay.park_dir(root, "map_b"))), "(L) B's overlay parked")
	c = MapOverlay.compose(_base(), root, "map_a")
	check(((c["doc"] as Dictionary)["walls"] as Array).any(func(w: Dictionary) -> bool: return str(w["id"]) == "only_on_a"), "(L) A again after switching back")
	# a legacy overlay (no base_id) is trusted; the same map parks nothing
	var leg := root.path_join("legacy")
	Store.ensure_dir(leg)
	MapOverlay.save_file(leg, MapOverlay.diff(base_a, e))
	eq(str(MapOverlay.compose(_base(), leg, "whatever")["dir"]), leg, "(L) an overlay without base_id is applied")
	eq(MapOverlay.park(leg, "whatever"), {"parked": "", "restored": false}, "(L) nothing parked for a legacy overlay")
	eq(MapOverlay.park(root, "map_a"), {"parked": "", "restored": false}, "(L) the same map parks nothing")
	check(MapOverlay.is_overlay_file("map_cave.up.png") and not MapOverlay.is_overlay_file("fog.png") and not MapOverlay.is_overlay_file("state.json") and not MapOverlay.is_overlay_file("map_overlay_old.json"), "(L) overlay file names")
