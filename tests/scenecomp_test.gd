extends Node
## wave 12 (KEY scene): Play composes a scene's map FILE + the scene's overlay; keep-in-scene, fork, orphans, M6 — headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/scenecomp_test.gd
## A  two scenes on ONE map file show different content in Play (the overlay is applied right after loading; _lib_doc =
##    the scene's prepared version); the map file is never written
## B  a later edit of the map file reaches both scenes except the fields a scene changed itself (also a live reload)
## C  N2: changes of items the map file deleted are listed once (Play toast / SceneMapOps.check_orphans_async) and dropped
##    from the overlay; the next load lists nothing
## D  "Reset scene" keeps the overlay; a first start seeds fog.png from the scene's prep fog (else the map file's fog)
## E  CampaignOps.duplicate_scene copies map_overlay.json + the scene's rasters + prep fog (no play state); the copy
##    composes the same map with its OWN raster copy
## F  N4 "Keep in this scene": placed pictures and a token made from a picture move into the overlay (map file
##    unchanged), ⌘Z / ⇧⌘Z (one step), "Reset scene" keeps them; undo refused when the overlay was edited since.
##    Scene editor P2 (states-only rule, SceneRules): the D2 override of a MAP object, the sub-layer switch and the grid
##    switch are no scene content any more — they stay play state (summary().stays, the question says so) and a
##    "Reset scene" drops them
## G  N1 fork = apply() with copied sidecars (painted mask, fog), the scene switches (play state kept, also while it
##    runs), the overlay goes, the base map file is untouched
## H  an overlay save of the scene editor reloads the running scene live (MapEditorView.scene_saved hook)
## I  old scenes: no overlay → exactly the map file (same signature), nothing written but state.json; an old state.json
##    loads unchanged
## J  M6 (LibAlignUpdate) with a scene overlay: the scene's added token is snapped like the map's, the overlay keeps only
##    the scene's own changes, users() names the scenes with own changes
## K  library map detail "Used by N scenes"; scene page summary text + fork dialog content
## L  (scene-fix #2 / #3) "Keep in this scene" / its undo / redo and a fork while the scene editor has the same scene
##    open: the editor's unsaved edits are saved first and kept, the editor shows the result (reopened), its next save
##    keeps the kept items; after a fork it edits the fork; refused while an edit runs in the editor
## M  (scene-fix #4) a refused keep-undo drops the older undo steps — the next ⌘Z never puts a kept picture on the map
##    twice (map object + scene item with the same id)
## (scene-fix #1) the process must exit with rc 0 — the scene page's orphan check is a tracked MapTasks task

var failures := 0
var checks := 0
var _tmp := ""
var mid := ""
var c: Dictionary = {}
var se: Dictionary = {}
var sa: Dictionary = {}   # "Camp after the raid" — with an overlay
var sb: Dictionary = {}   # "Camp before the raid" — none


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


func wait_s(s: float) -> void:
	await get_tree().create_timer(s).timeout


func _wall(x: float, id: String) -> Dictionary:
	var w := Model.wall()
	w["id"] = id
	w["points"] = [[x, 100.0], [x, 900.0]]
	return w


## A light (package P3: the scene editor adds lights, never walls — the states-only rule).
func _lamp(x: float, id: String) -> Dictionary:
	var l := Model.light()
	l["id"] = id
	l["pos"] = [x, 500.0]
	return l


func _find(doc: Dictionary, key: String, id: String) -> Dictionary:
	for it: Variant in doc.get(key, []):
		if it is Dictionary and str((it as Dictionary).get("id", "")) == id:
			return it
	return {}


func _md5(id: String) -> String:
	return FileAccess.get_md5(Library.doc_path(id))


func _png(path: String, w: int, h: int, col: Color) -> void:
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color.BLACK)
	img.fill_rect(Rect2i(w / 4, h / 4, w / 2, h / 2), col)
	img.save_png(path)


## Build a scene's overlay like the scene editor does: compose, mutate the composed doc, diff, save.
func _overlay(sc: Dictionary, mutate: Callable, extra: Dictionary = {}) -> Dictionary:
	var sdir := Campaigns.scene_dir(sc)
	var cc := MapOverlay.compose(Library.load_doc(mid), sdir, mid)
	var d: Dictionary = cc["doc"]
	mutate.call(d)
	var opts := {"scene_dir": sdir, "base_id": mid, "base_sig": MapOverlay.file_sig(Library.doc_path(mid))}
	opts.merge(extra, true)
	var ov := MapOverlay.diff(cc["base"], d, opts)
	MapOverlay.save_file(sdir, ov)
	return ov


func _start(sc: Dictionary) -> void:
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(3)


func run() -> void:
	await Library.wait_idle()
	get_tree().root.theme = AppTheme.build()
	_tmp = App.cache_dir("scenecomp_src")
	Store.ensure_dir(_tmp)
	for spec: Array in [["sc-red", Color8(240, 0, 0)], ["sc-face", Color8(250, 200, 200)]]:
		var img := Image.create(256, 256, false, Image.FORMAT_RGBA8)
		img.fill(spec[1])
		MapAssets.register_texture(str(spec[0]), ImageTexture.create_from_image(img))
	var doc := Model.map("Camp", 2000, 1500)
	doc["walls"] = [_wall(300, "w1"), _wall(600, "w2")]
	var l1 := Model.light()
	l1["id"] = "l1"
	l1["pos"] = [500.0, 500.0]
	var l2 := Model.light()
	l2["id"] = "l2"
	l2["pos"] = [900.0, 500.0]
	doc["lights"] = [l1, l2]
	var o1 := Model.map_object("tent")
	o1["id"] = "o1"
	o1["pos"] = [700.0, 700.0]
	var o2 := Model.map_object("barrel")
	o2["id"] = "o2"
	o2["pos"] = [1100.0, 700.0]
	doc["objects"] = [o1, o2]
	var item := Library.create_item("map", "Camp", {"doc": doc})
	mid = str(item["id"])
	Library.flush()
	c = Campaigns.create_campaign("Raid")
	se = Campaigns.create_session(str(c["id"]), "Night")
	sa = Campaigns.create_scene(str(c["id"]), str(se["id"]), "Camp after the raid")
	sa["map_id"] = mid
	Campaigns.save_scene(sa)
	sb = Campaigns.create_scene(str(c["id"]), str(se["id"]), "Camp before the raid")
	sb["map_id"] = mid
	Campaigns.save_scene(sb)
	# scene A: a palisade wall, the second light gone, the tent moved, darker, the first light dimmer
	_overlay(sa, func(d: Dictionary) -> void:
		(d["walls"] as Array).append(_wall(1500, "ws"))
		(d["lights"] as Array).assign((d["lights"] as Array).filter(func(l: Dictionary) -> bool: return str(l["id"]) != "l2"))
		_find(d, "objects", "o1")["pos"] = [800.0, 900.0]
		_find(d, "lights", "l1")["bright"] = 2.0
		_find(d, "walls", "w2")["door"] = 1
		(d["environment"] as Dictionary)["darkness"] = 0.3)
	var h0 := _md5(mid)
	await _test_a(h0)
	await _test_b()
	await _test_c()
	await _test_d()
	await _test_e()
	await _test_f()
	await _test_g()
	await _test_h()
	await _test_i()
	await _test_j()
	await _test_k()
	await _test_l()
	await _test_m()
	await _test_n()
	Play.stop()
	# scene-fix #1: nothing of this test may be left on the pool at quit
	MapTasks.join_all()
	print("scenecomp_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ================================================================ A

func _test_a(h0: String) -> void:
	await _start(sa)
	var m := Play.active_map()
	check(not _find(m, "walls", "ws").is_empty(), "(A) scene A shows its own wall")
	check(_find(m, "lights", "l2").is_empty(), "(A) scene A: the removed light is gone")
	eq(_find(m, "objects", "o1").get("pos"), [800.0, 900.0], "(A) scene A: the moved tent")
	eq((m["environment"] as Dictionary).get("darkness"), 0.3, "(A) scene A: its darkness")
	eq(Play.overlay_dir, Campaigns.scene_dir(sa), "(A) Play knows the overlay folder")
	check(not _find(Play._lib_doc, "walls", "ws").is_empty(), "(A) _lib_doc = the scene's PREPARED version (D2 base)")
	check(not Play.get_view().find_item("wall", "ws").is_empty(), "(A) the live MapView has the scene's wall")
	await _start(sb)
	m = Play.active_map()
	check(_find(m, "walls", "ws").is_empty(), "(A) scene B: no wall of scene A")
	check(not _find(m, "lights", "l2").is_empty(), "(A) scene B: the map file's light")
	eq(_find(m, "objects", "o1").get("pos"), [700.0, 700.0], "(A) scene B: the tent where the map file has it")
	eq(Play.overlay_dir, "", "(A) scene B has no overlay")
	eq(_md5(mid), h0, "(A) the map file was never written")

# ================================================================ B

func _test_b() -> void:
	var d := Library.load_doc(mid)
	_find(d, "objects", "o1")["pos"] = [100.0, 100.0]     # scene A moved it: scene A keeps its position
	_find(d, "objects", "o2")["pos"] = [1500.0, 300.0]    # nobody changed it: flows through
	(d["walls"] as Array).append(_wall(1800, "wnew"))
	Library.save_doc(mid, d)
	await _start(sa)
	var m := Play.active_map()
	eq(_find(m, "objects", "o1").get("pos"), [800.0, 900.0], "(B) scene A keeps its own tent position")
	eq(_find(m, "objects", "o2").get("pos"), [1500.0, 300.0], "(B) scene A gets the map file's barrel move")
	check(not _find(m, "walls", "wnew").is_empty() and not _find(m, "walls", "ws").is_empty(), "(B) scene A: new map wall + its own wall")
	# live: the map file changes while scene A runs → in place, the scene's own fields still win
	var d2 := Library.load_doc(mid)
	_find(d2, "objects", "o2")["rotation"] = 45.0
	_find(d2, "objects", "o1")["pos"] = [50.0, 50.0]
	Library.save_doc(mid, d2)
	check(Play.reload_map_live(), "(B) live reload of the map file")
	m = Play.active_map()
	eq(_find(m, "objects", "o2").get("rotation"), 45.0, "(B) live: the barrel's rotation arrived")
	eq(_find(m, "objects", "o1").get("pos"), [800.0, 900.0], "(B) live: the scene's tent position still wins")
	check(not Play.get_view().find_item("wall", "ws").is_empty(), "(B) live: the scene's wall is still there")
	await _start(sb)
	m = Play.active_map()
	eq(_find(m, "objects", "o1").get("pos"), [50.0, 50.0], "(B) scene B shows the map file's tent")
	check(_find(m, "walls", "ws").is_empty(), "(B) scene B still has no scene wall")

# ================================================================ C

func _test_c() -> void:
	Play.stop()
	var d := Library.load_doc(mid)
	(d["lights"] as Array).assign((d["lights"] as Array).filter(func(l: Dictionary) -> bool: return str(l["id"]) != "l1"))
	Library.save_doc(mid, d)
	await _start(sa)
	eq(Play.last_orphans.size(), 1, "(C) Play lists the change of the deleted light once")
	var ov := MapOverlay.load_file(Campaigns.scene_dir(sa))
	check(not (((ov.get("levels", {}) as Dictionary).get("main", {}) as Dictionary).get("change", {}) as Dictionary).has("lights"), "(C) the orphan was dropped from the overlay")
	check(not _find(Play.active_map(), "walls", "ws").is_empty(), "(C) the scene's other changes stay")
	await _start(sb)
	await _start(sa)
	eq(Play.last_orphans.size(), 0, "(C) the next load lists nothing")
	# the scene page's check (worker): the map file deletes w2, which the scene made a door
	Play.stop()
	var d2 := Library.load_doc(mid)
	(d2["walls"] as Array).assign((d2["walls"] as Array).filter(func(w: Dictionary) -> bool: return str(w["id"]) != "w2"))
	Library.save_doc(mid, d2)
	var got := {"n": 0, "text": ""}
	var cb := func(t: String) -> void:
		got["n"] = int(got["n"]) + 1
		got["text"] = t
	SceneMapOps.check_orphans_async(Campaigns.find_scene(str(sa["id"])), cb)
	# scene-fix #1: the worker read is a TRACKED task (joined at the latest at quit) — an unwaited pool task crashed the
	# app on quit (SIGSEGV, rc 134)
	check(MapTasks.pending() >= 1, "(C) the orphan check runs as a tracked MapTasks task")
	for i in 120:
		if int(got["n"]) > 0:
			break
		await frames(1)
	eq(got["n"], 1, "(C) the scene page's check found the orphan")
	check(str(got["text"]).contains(I18n.t("1 change of an item the map file no longer has")), "(C) banner text (%s)" % str(got["text"]))
	SceneMapOps.check_orphans_async(Campaigns.find_scene(str(sa["id"])), cb)
	await frames(30)
	eq(got["n"], 1, "(C) listed once: a second check finds nothing")

# ================================================================ D

func _test_d() -> void:
	var sdir := Campaigns.scene_dir(sa)
	_png(sdir.path_join(MapOverlay.PREP_FOG), 64, 48, Color.WHITE)
	var ov := MapOverlay.load_file(sdir)
	ov["prep_fog"] = MapOverlay.PREP_FOG
	MapOverlay.save_file(sdir, ov)
	var ov_md5 := FileAccess.get_md5(MapOverlay.path(sdir))
	await _start(sa)
	Play.reset_scene()
	await frames(2)
	eq(FileAccess.get_md5(MapOverlay.path(sdir)), ov_md5, "(D) Reset keeps the overlay")
	check(not _find(Play.active_map(), "walls", "ws").is_empty(), "(D) after Reset the scene still shows its own wall")
	check(FileAccess.file_exists(sdir.path_join("fog.png")), "(D) a first start seeds fog.png")
	eq(FileAccess.get_md5(sdir.path_join("fog.png")), FileAccess.get_md5(sdir.path_join(MapOverlay.PREP_FOG)), "(D) …from the scene's prep fog")
	# scene B (no overlay): the map file's own initial fog (map editor) is the seed
	var mfog := Library.doc_path(mid).get_basename() + ".fog.png"
	_png(mfog, 64, 48, Color(0.5, 0.5, 0.5))
	await _start(sb)
	Play.reset_scene()
	await frames(2)
	var bdir := Campaigns.scene_dir(sb)
	eq(FileAccess.get_md5(bdir.path_join("fog.png")), FileAccess.get_md5(mfog), "(D) without a prep fog the map file's initial fog seeds")
	DirAccess.remove_absolute(mfog)

# ================================================================ E

func _test_e() -> void:
	Play.stop()
	var sdir := Campaigns.scene_dir(sa)
	# a scene raster (the scene's own painted terrain)
	_png(sdir.path_join("map_terrain.png"), 32, 32, Color.GREEN)
	var ov := MapOverlay.load_file(sdir)
	ov["rasters"] = {"terrain:main": "map_terrain.png"}
	MapOverlay.save_file(sdir, ov)
	var play_files: Array[String] = ["state.json.lastgood", "state.json.corrupt-20261222-101010", "fog.png.corrupt-20261222-101010", "fog.up.png"]
	for f in play_files:
		Store.write_text(sdir.path_join(f), "x")
	var cp := CampaignOps.duplicate_scene(Campaigns.find_scene(str(sa["id"])))
	var cdir := Campaigns.scene_dir(cp)
	for f in play_files:
		check(not FileAccess.file_exists(cdir.path_join(f)), "(E) not copied: " + f)
		DirAccess.remove_absolute(sdir.path_join(f))
	check(FileAccess.file_exists(MapOverlay.path(cdir)), "(E) the copy has map_overlay.json")
	eq(MapOverlay.load_file(cdir), MapOverlay.load_file(sdir), "(E) …with the same changes")
	check(FileAccess.file_exists(cdir.path_join("map_terrain.png")) and FileAccess.file_exists(cdir.path_join(MapOverlay.PREP_FOG)), "(E) rasters + prep fog copied")
	check(not FileAccess.file_exists(cdir.path_join("state.json")) and not FileAccess.file_exists(cdir.path_join("fog.png")), "(E) no play state copied")
	var cc := SceneMapOps.compose(cp)
	check(not _find(cc["doc"], "walls", "ws").is_empty(), "(E) the copy composes the scene's version")
	var tf := MapMaskLayer.resolve_path(str((cc["doc"]["terrain"] as Dictionary).get("file", "")))
	eq(tf, cdir.path_join("map_terrain.png"), "(E) the copy's terrain is its OWN raster copy")
	await _start(cp)
	check(not _find(Play.active_map(), "walls", "ws").is_empty(), "(E) the copy plays the scene's version")
	eq(FileAccess.get_md5(cdir.path_join("fog.png")), FileAccess.get_md5(cdir.path_join(MapOverlay.PREP_FOG)), "(E) the copy's first start seeds its prep fog")

# ================================================================ F

func _test_f() -> void:
	await _start(sa)
	var sdir := Campaigns.scene_dir(sa)
	var h0 := _md5(mid)
	var pic := Play.items.place("sc-red", Vector2(400, 400), "prop")
	var pid := str(pic.get("id", ""))
	var tk := Play.items.place("sc-face", Vector2(1200, 1200), "character")
	var tid := str(tk.get("id", ""))
	check(not pid.is_empty() and str(tk.get("kind", "")) == "token", "(F) fixture: a picture + a token made from a picture")
	Play.items.set_map_override("object", "o2", {"gm_only": true})
	Play.items.set_layer_players("objects", false)
	Play.items.toggle_grid()
	var s := PlaySceneKeep.summary()
	check(int(s["items"]) == 1 and int(s["tokens"]) == 1 and int(s["overrides"]) == 0 and int(s["total"]) == 2, "(F) summary: what moves %s" % str(s))
	var stays: Dictionary = s["stays"]
	check(int(stays["overrides"]) == 1 and int(stays["layers"]) == 1 and int(stays["grid"]) == 1 and int(s["stays_total"]) == 3, "(F) summary: what stays play state (states-only rule) %s" % str(stays))
	eq(s["refused"], "", "(F) keep is possible")
	var content := PlaySceneKeep.confirm_content(s)
	check(content.find_child("KeepRows", true, false) != null and (content.find_child("KeepRows", true, false) as Node).get_child_count() == 2, "(F) the question lists 2 kinds of changes")
	check(content.find_child("KeepStays", true, false) != null, "(F) …and says what stays play state")
	content.free()
	var before := MapOverlay.load_file(sdir)
	check(PlaySceneKeep.keep(), "(F) keep")
	var ov := MapOverlay.load_file(sdir)
	var lv: Dictionary = (ov.get("levels", {}) as Dictionary).get("main", {})
	var adds: Array = ((lv.get("add", {}) as Dictionary).get("objects", []) as Array)
	var kept: Array = adds.filter(func(o: Dictionary) -> bool: return str(o["id"]) == pid)
	check(kept.size() == 1 and str((kept[0] as Dictionary).get("frame", "x")) == "", "(F) the placed picture is a map object of the overlay")
	# gate P2: a kept picture avoids a sub-layer hidden from the players in play when another one can hold it (pure)
	var kdata := {"layers": [Model.sublayer("objects", "Objects", "prop"), Model.sublayer("props2", "Props 2", "prop")]}
	eq(PlaySceneKeep._layer_for(kdata, "prop", false, {"objects": true}), "props2", "(F) keep: a play-hidden sub-layer is avoided when another fits")
	var kdata1 := {"layers": [Model.sublayer("objects", "Objects", "prop")]}
	eq(PlaySceneKeep._layer_for(kdata1, "prop", false, {"objects": true}), "objects", "(F) keep: …and used when it is the only one (no new sub-layer)")
	eq((kdata1["layers"] as Array).size(), 1, "(F) keep: no sub-layer added (states-only rule)")
	if kept.size() == 1:
		# the sub-layer switch is play state now (states-only rule): the picture lands on the map's Props sub-layer
		var kl := MapLayers.find_layer(MapLayers.layers_of(MapLevels.data_of(Play.active_map(), "main")), str((kept[0] as Dictionary).get("layer", "")))
		check(MapLayers.layer_frame(kl) == "prop" and not bool(kl.get("overhead", false)), "(F) …on a Props sub-layer of the map (%s)" % str(kl))
	var tadds: Array = ((lv.get("add", {}) as Dictionary).get("tokens", []) as Array)
	check(tadds.any(func(t: Dictionary) -> bool: return str(t["id"]) == tid and not t.has("scene_item")), "(F) the token made from a picture is a map token of the overlay")
	check(not (((lv.get("change", {}) as Dictionary).get("objects", {}) as Dictionary).has("o2")), "(F) the D2 override of a MAP object is no scene change (states-only rule)")
	check(not (ov.get("sections", {}) as Dictionary).has("main") or not ((ov["sections"] as Dictionary)["main"] as Dictionary).has("grid"), "(F) the grid switch is no scene change")
	check(not ((lv.get("change", {}) as Dictionary).has("layers")), "(F) the sub-layer switch is no scene change")
	eq(SceneRules.filter_overlay(ov)["dropped"], SceneRules.filter_overlay(before)["dropped"], "(F) keep added nothing the states-only rule forbids (the fixture's old scene-mode changes stay untouched)")
	check(Play.items.list.is_empty(), "(F) the kept picture left the runtime")
	check(Play.items.map_over.has("o2") and not Play.items.grid_over.is_empty() and not Play.items.layer_gm.is_empty(), "(F) the override, the grid and the sub-layer switch stay play state")
	var st: Dictionary = Store.read_json(sdir.path_join("state.json"), {})
	check(((st.get("items", {}) as Dictionary).get("list", []) as Array).is_empty() and ((st.get("items", {}) as Dictionary).get("map_over", {}) as Dictionary).has("o2"), "(F) state.json: no runtime pictures, the map override stays")
	check(not _find(Play.active_map(), "objects", pid).is_empty(), "(F) the picture is part of the scene's map now")
	check(not bool(Play.find_token(tid).get("scene_item", false)) and not Play.find_token(tid).is_empty(), "(F) the live token is a map token")
	check(not Play.items.grid_shown(), "(F) the grid stays hidden (play state)")
	eq(_md5(mid), h0, "(F) the map file was never written")
	# ⌘Z: one step back
	check(Play.items.undo(), "(F) undo")
	eq(MapOverlay.load_file(sdir), before, "(F) undo: the overlay as before")
	check(Play.items.list.size() == 1 and Play.items.map_over.has("o2") and not Play.items.grid_over.is_empty(), "(F) undo: the play changes are back")
	check(bool(Play.find_token(tid).get("scene_item", false)), "(F) undo: the token is a scene token again")
	check(_find(Play.active_map(), "objects", pid).is_empty(), "(F) undo: the picture is a scene item again (not a map object)")
	check(Play.items.redo(), "(F) redo")
	eq(MapOverlay.load_file(sdir), ov, "(F) redo: the overlay again")
	check(Play.items.list.is_empty(), "(F) redo: runtime clean again")
	# Reset keeps it
	Play.reset_scene()
	await frames(2)
	check(not _find(Play.active_map(), "objects", pid).is_empty(), "(F) after Reset the kept picture is there")
	check(not bool(_find(Play.active_map(), "objects", "o2").get("gm_only", false)), "(F) after Reset o2 is the map's again (its override was play state)")
	check(not Play.find_token(tid).is_empty(), "(F) after Reset the kept token is there")
	# undo refused when the overlay was edited since
	var pic2 := Play.items.place("sc-red", Vector2(600, 400), "prop")
	check(PlaySceneKeep.keep(), "(F) keep again")
	var ov2 := MapOverlay.load_file(sdir)
	ov2["sections"] = (ov2.get("sections", {}) as Dictionary)
	(((ov2["sections"] as Dictionary).get_or_add("main", {}) as Dictionary).get_or_add("environment", {}) as Dictionary)["darkness"] = 0.9
	MapOverlay.save_file(sdir, ov2)
	check(not Play.items.undo(), "(F) undo refused: the scene's changes were edited since")
	check(not _find(MapOverlay.load_file(sdir).get("levels", {}).get("main", {}).get("add", {}), "objects", str(pic2["id"])).is_empty(), "(F) …and the overlay stays")
	eq(_md5(mid), h0, "(F) the map file is still unchanged")

# ================================================================ G

func _test_g() -> void:
	await _start(sa)
	var sdir := Campaigns.scene_dir(sa)
	var h0 := _md5(mid)
	var before := MapOverlay.compose(Library.load_doc(mid), sdir, mid)
	var bdoc: Dictionary = before["doc"]
	var raster_md5 := FileAccess.get_md5(sdir.path_join("map_terrain.png"))
	var prep_md5 := FileAccess.get_md5(sdir.path_join(MapOverlay.PREP_FOG))
	var run_item := Play.items.place("sc-red", Vector2(300, 1200), "prop")   # play state that must survive the fork
	Play.save_now()
	var it := SceneMapOps.fork(Campaigns.find_scene(str(sa["id"])), "Camp – after")
	check(not it.is_empty() and str(it.get("kind", "")) == "map", "(G) fork made a map file")
	var nid := str(it.get("id", ""))
	eq(str(Campaigns.find_scene(str(sa["id"])).get("map_id", "")), nid, "(G) the scene uses the fork")
	eq(str((Store.read_json(sdir.path_join("state.json"), {}) as Dictionary).get("map_id", "")), nid, "(G) state.json follows")
	check(not FileAccess.file_exists(MapOverlay.path(sdir)) and not FileAccess.file_exists(sdir.path_join("map_terrain.png")) and not FileAccess.file_exists(sdir.path_join(MapOverlay.PREP_FOG)), "(G) the overlay + its files left the scene")
	eq(_md5(mid), h0, "(G) the base map file is untouched")
	var ndoc := MapOverlay.normalize(Library.load_doc(nid))
	var a := bdoc.duplicate(true)
	for d: Dictionary in [a, ndoc]:
		(d["terrain"] as Dictionary)["file"] = ""
		d.erase("name")
	check(MapOverlay.same_content(ndoc, a), "(G) the fork = apply(map file, overlay) (%s)" % str(MapOverlay.diff(a, ndoc)))
	var nf := MapMaskLayer.resolve_path(str((Library.load_doc(nid)["terrain"] as Dictionary).get("file", "")))
	check(nf.begins_with(Library.doc_path(nid).get_basename()), "(G) the painted mask is the fork's own copy (%s)" % nf)
	eq(FileAccess.get_md5(nf), raster_md5, "(G) …with the scene's painting")
	eq(FileAccess.get_md5(Library.doc_path(nid).get_basename() + ".fog.png"), prep_md5, "(G) the scene's initial fog is the fork's")
	check(Play.has_map() and str(Play.active_scene().get("map_id", "")) == nid, "(G) the running scene switched to the fork")
	eq(Play.overlay_dir, "", "(G) …without an overlay")
	check(not Play.items.find(str(run_item.get("id", ""))).is_empty(), "(G) the play state survived (placed picture)")
	check(not _find(Play.active_map(), "walls", "ws").is_empty(), "(G) the fork shows the scene's wall")
	# scene B still on the original map file, unchanged
	eq(str(Campaigns.find_scene(str(sb["id"])).get("map_id", "")), mid, "(G) the other scene stays on the map file")
	# back to the original map for the next sections
	Play.stop()
	sa = Campaigns.find_scene(str(sa["id"]))
	sa["map_id"] = mid
	Campaigns.save_scene(sa)

# ================================================================ H

func _test_h() -> void:
	await _start(sb)
	var before := Play.live_reloads
	var ed := SceneEditorView.new()
	add_child(ed)
	await frames(3)
	ed.open({"scene_id": str(sb["id"])})
	await frames(3)
	check(ed.scene.active(), "(H) the scene editor opened scene B")
	ed.add_items("Add light", [{"kind": "light", "item": _lamp(1700, "wh")}])
	ed.save_now(true)
	await frames(2)
	await wait_s(Play.RELOAD_DEBOUNCE + 0.4)
	await frames(2)
	check(Play.live_reloads > before, "(H) the overlay save reloaded the running scene")
	check(not _find(Play.active_map(), "lights", "wh").is_empty(), "(H) the running scene shows the scene editor's light")
	eq(Play.overlay_dir, Campaigns.scene_dir(sb), "(H) scene B is composed with its new overlay")
	ed.close_map()
	ed.queue_free()
	await frames(2)

# ================================================================ I

func _test_i() -> void:
	Play.stop()
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Old scene")
	sc["map_id"] = mid
	Campaigns.save_scene(sc)
	var sdir := Campaigns.scene_dir(sc)
	var plain := Play.map_doc_for(mid)
	eq(Play.map_signature(mid, Play.scene_map_doc(sc, mid, {}), ""), Play.map_signature(mid, plain), "(I) no overlay: exactly the map file")
	# an old state.json (before wave 12): a token moved in play, items v1
	var d := Library.load_doc(mid)
	var tk := Model.token("Orc")
	tk["id"] = "orc"
	tk["pos"] = [500.0, 500.0]
	(d["tokens"] as Array).append(tk)
	Library.save_doc(mid, d)
	var moved := tk.duplicate(true)
	moved["pos"] = [650.0, 550.0]
	Store.write_json(sdir.path_join("state.json"), {"version": 1, "map_id": mid, "map": {"tokens": [moved], "doors": {}},
		"map_token_ids": ["orc"], "items": {"version": 1, "list": []}})
	await _start(sc)
	eq(Play.find_token("orc").get("pos"), [650.0, 550.0], "(I) an old state.json loads unchanged")
	check(_find(Play.active_map(), "walls", "ws").is_empty(), "(I) no scene changes of other scenes")
	eq(Play.overlay_dir, "", "(I) no overlay")
	Play.save_now()
	var files := Array(DirAccess.get_files_at(sdir))
	files.sort()
	eq(files, ["scene.json", "state.json", "state.json.lastgood"], "(I) nothing but the play state is written")

# ================================================================ J

func _test_j() -> void:
	Play.stop()
	var meta := {"w": 1000, "h": 800}
	var pic := Library.create_item("image", "Ruins", {"category": "map_image", "meta": meta})
	var pid := str(pic["id"])
	var live := Library.get_item(pid)
	MapFit.store(live, MapFit.make("square", Vector2(100, 100), Vector2.ZERO))
	Library.save_item(live)
	var m := CampaignOps.create_map_from_asset(Library.get_item(pid), "Ruins")
	var rmid := str(m["id"])
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Ruins at night")
	sc["map_id"] = rmid
	Campaigns.save_scene(sc)
	var sdir := Campaigns.scene_dir(sc)
	# the scene adds a token on a cell (cell 3,2 centre = 350, 250)
	var cc := MapOverlay.compose(Library.load_doc(rmid), sdir, rmid)
	var d: Dictionary = cc["doc"]
	var tk := Model.token("Ghost")
	tk["id"] = "ghost"
	tk["pos"] = [350.0, 250.0]
	(d["tokens"] as Array).append(tk)
	MapOverlay.save_file(sdir, MapOverlay.diff(cc["base"], d, {"scene_dir": sdir, "base_id": rmid}))
	var u0 := LibAlignUpdate.users(pid)
	check((u0["maps"] as Array).size() == 1 and int((u0["maps"][0] as Dictionary).get("scene_changes", 0)) == 1, "(J) users() names the map with 1 scene with own changes")
	var q := LibAlignUpdate.question_content(u0)
	var txt := ""
	for l: Node in q.find_children("*", "Label", true, false):
		txt += (l as Label).text + "\n"
	check(txt.contains(I18n.t("1 scene with its own changes (updated too)")), "(J) the question says so")
	q.free()
	# the picture's grid becomes 80 px per cell
	var old := LibAlignUpdate.save_held(pid, MapFit.make("square", Vector2(80, 80), Vector2.ZERO))
	var u := LibAlignUpdate.pending_users(pid, old)
	var stats := LibAlignUpdate.apply(pid, old, u)
	eq(int(stats.get("maps", 0)), 1, "(J) the map file was updated")
	var after := MapOverlay.compose(Library.load_doc(rmid), sdir, rmid)
	var g: Dictionary = (after["doc"] as Dictionary)["grid"]
	var gp := MapGeo.grid_px(g)
	var gt := _find(after["doc"], "tokens", "ghost")
	var p := Store.v2(gt.get("pos", [0, 0]))
	check(p.distance_to(MapGeo.snap_center(p, g, 1.0)) < 0.01 and absf(gp - 80.0) < 0.5, "(J) the scene's token stands on a cell of the new grid (%s, grid %s)" % [str(p), str(gp)])
	var cnt := MapOverlay.counts(after["overlay"])
	check(int(cnt["added"]) == 1 and int(cnt["changed"]) == 0 and int(cnt["sections"]) == 0, "(J) the overlay keeps only the scene's own change (%s)" % str(cnt))

# ================================================================ K

func _test_k() -> void:
	var det := LibDetail.new()
	add_child(det)
	var row := det.scenes_row(mid)
	var ids: PackedStringArray = row.get_meta("scene_ids", PackedStringArray())
	check(ids.has(str(sa["id"])) and ids.has(str(sb["id"])), "(K) the map detail names the scenes using the map file (%s)" % str(ids))
	row.free()
	det.queue_free()
	var s := SceneMapOps.summary(Campaigns.find_scene(str(sb["id"])))
	check(int(s["shared"]) >= 3 and int(s["changes"]) > 0, "(K) summary %s" % str(s))
	var t := SceneMapOps.summary_text(s)
	check(t.contains(I18n.t("shared by %d scenes") % int(s["shared"])) and t.contains(I18n.t("1 scene change") if int(s["changes"]) == 1 else I18n.t("%d scene changes") % int(s["changes"])), "(K) summary text: %s" % t)
	var fc := SceneMapOps.fork_content(Campaigns.find_scene(str(sa["id"])))
	var fe := fc.find_child("ForkName", true, false) as LineEdit
	check(fe != null and fe.text == "Camp – Camp after the raid", "(K) the fork dialog proposes “<map> – <scene>”")
	fc.free()

# ================================================================ L (scene-fix #2 / #3)

func _ov_has(sdir: String, key: String, id: String) -> bool:
	var add: Dictionary = (((MapOverlay.load_file(sdir).get("levels", {}) as Dictionary).get("main", {}) as Dictionary).get("add", {}) as Dictionary)
	return (add.get(key, []) as Array).any(func(o: Variant) -> bool: return o is Dictionary and str((o as Dictionary).get("id", "")) == id)


func _test_l() -> void:
	Play.stop()
	var s := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Camp – keep with the editor open")
	s["map_id"] = mid
	Campaigns.save_scene(s)
	var sid := str(s["id"])
	var sdir := Campaigns.scene_dir(s)
	var h0 := _md5(mid)
	var ed := SceneEditorView.new()
	add_child(ed)
	await frames(3)
	ed.open({"scene_id": sid})
	await frames(3)
	check(ed.scene.active() and ed.scene.scene_id() == sid, "(L) fixture: the scene editor has the scene open")
	ed.add_items("Add light", [{"kind": "light", "item": _lamp(1500, "le1")}])
	ed.save_now(true)
	await frames(2)
	# an UNSAVED edit in the scene editor while Play keeps
	ed.add_items("Add light", [{"kind": "light", "item": _lamp(1600, "le2")}])
	check(ed.dirty, "(L) fixture: the editor has an unsaved edit")
	await _start(s)
	var pid := str(Play.items.place("sc-red", Vector2(400, 400), "prop").get("id", ""))
	# an edit still running in the scene editor (a drag) refuses the keep
	ed.hist.begin("Drag")
	check(not PlaySceneKeep.keep(), "(L) keep refused while an edit runs in the scene editor")
	check(Play.items.list.size() == 1 and not _ov_has(sdir, "objects", pid), "(L) …nothing moved")
	ed.hist.rollback()
	check(PlaySceneKeep.keep(), "(L) keep with the scene editor open")
	check(_ov_has(sdir, "objects", pid), "(L) the kept picture is in the overlay")
	check(_ov_has(sdir, "lights", "le2"), "(L) the editor's unsaved light was saved first (not lost)")
	check(ed.scene.active() and not _find(ed.doc, "objects", pid).is_empty(), "(L) the open scene editor shows the kept picture (reopened)")
	check(not _find(ed.doc, "lights", "le2").is_empty(), "(L) …and still its own light")
	# ⌘Z while an edit runs in the editor: refused for now, the step stays
	ed.hist.begin("Drag")
	check(not Play.items.undo(), "(L) undo refused while an edit runs in the scene editor")
	check(Play.items.can_undo(), "(L) …the keep step stays for a later ⌘Z")
	ed.hist.rollback()
	check(Play.items.undo(), "(L) ⌘Z with the scene editor open")
	check(not _ov_has(sdir, "objects", pid) and _ov_has(sdir, "lights", "le2"), "(L) undo: the overlay without the picture, with the editor's light")
	check(_find(ed.doc, "objects", pid).is_empty(), "(L) undo: the scene editor no longer shows the kept picture")
	check(Play.items.redo(), "(L) ⇧⌘Z with the scene editor open")
	check(_ov_has(sdir, "objects", pid) and not _find(ed.doc, "objects", pid).is_empty(), "(L) redo: overlay + editor have the picture again")
	# the GM goes back to the editor ("Edit for this scene" = navigate {scene_id}: the cached view is not reopened) and
	# edits: the kept picture must survive the editor's next save
	ed.open({"scene_id": sid})
	await frames(2)
	ed.add_items("Add light", [{"kind": "light", "item": _lamp(1700, "le3")}])
	ed.save_now(true)
	await frames(2)
	check(_ov_has(sdir, "objects", pid) and _ov_has(sdir, "lights", "le3"), "(L) after an edit + save in the scene editor the kept picture is still in the overlay")
	# a fork while the scene editor has the scene open
	ed.hist.begin("Drag")
	check(SceneMapOps.fork(Campaigns.find_scene(sid), "Camp – fork with the editor open").is_empty(), "(L) fork refused while an edit runs in the scene editor")
	eq(str(Campaigns.find_scene(sid).get("map_id", "")), mid, "(L) …the scene stays on its map file")
	ed.hist.rollback()
	ed.add_items("Add light", [{"kind": "light", "item": _lamp(1750, "le4")}])   # unsaved
	var it := SceneMapOps.fork(Campaigns.find_scene(sid), "Camp – fork with the editor open")
	var nid := str(it.get("id", ""))
	check(not nid.is_empty(), "(L) fork with the scene editor open")
	check(ed.scene.active() and ed.scene.base_id == nid, "(L) after the fork the scene editor edits the scene on the fork (%s)" % ed.scene.base_id)
	check(not _find(Library.load_doc(nid), "lights", "le4").is_empty() and not _find(ed.doc, "lights", "le4").is_empty(), "(L) the editor's unsaved light is part of the fork")
	check(not _find(Library.load_doc(nid), "objects", pid).is_empty(), "(L) the kept picture is part of the fork")
	ed.add_items("Add light", [{"kind": "light", "item": _lamp(1800, "lf")}])
	ed.save_now(true)
	await frames(2)
	var cc := SceneMapOps.compose(Campaigns.find_scene(sid))
	check(not cc.is_empty() and not _find(cc["doc"], "lights", "lf").is_empty(), "(L) a later edit in the scene editor reaches the scene (overlay of the fork)")
	eq(MapOverlay.base_of(sdir), nid, "(L) …the scene's overlay belongs to the fork")
	eq(_md5(mid), h0, "(L) the base map file is untouched")
	Play.stop()
	ed.close_map()
	ed.queue_free()
	await frames(2)

# ================================================================ M (scene-fix #4)

func _test_m() -> void:
	Play.stop()
	var s := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Camp – undo after keep")
	s["map_id"] = mid
	Campaigns.save_scene(s)
	var sdir := Campaigns.scene_dir(s)
	await _start(s)
	var id1 := str(Play.items.place("sc-red", Vector2(400, 400), "prop").get("id", ""))
	Play.items.place("sc-red", Vector2(800, 400), "prop")
	check(Play.items.can_undo(), "(M) fixture: the placements are undo steps")
	check(PlaySceneKeep.keep(), "(M) keep")
	# the scene's changes are edited elsewhere (scene editor of another device / process)
	var ov := MapOverlay.load_file(sdir)
	(((ov.get_or_add("sections", {}) as Dictionary).get_or_add("main", {}) as Dictionary).get_or_add("environment", {}) as Dictionary)["darkness"] = 0.7
	MapOverlay.save_file(sdir, ov)
	check(not Play.items.undo(), "(M) undo of the keep refused (the overlay was edited since)")
	check(not Play.items.can_undo(), "(M) …the older steps are dropped too (their play state holds the kept pictures)")
	check(not Play.items.undo(), "(M) the next ⌘Z changes nothing")
	var n := (Play.active_map().get("objects", []) as Array).filter(func(o: Variant) -> bool: return o is Dictionary and str((o as Dictionary).get("id", "")) == id1).size()
	check(n == 1 and Play.items.find(id1).is_empty(), "(M) the kept picture is on the map ONCE (map objects %d, scene item %s)" % [n, str(not Play.items.find(id1).is_empty())])
	Play.save_now()
	var st: Dictionary = Store.read_json(sdir.path_join("state.json"), {})
	check(((st.get("items", {}) as Dictionary).get("list", []) as Array).is_empty(), "(M) state.json has no copy of the kept pictures")
	Play.stop()

# ================================================================ N

## P8 gate: "Keep in this scene" keeps the start migration's marker (SceneMigration.SETUP_KEY) in the overlay it writes.
func _test_n() -> void:
	Play.stop()
	var s := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Camp – keep keeps the setup marker")
	s["map_id"] = mid
	Campaigns.save_scene(s)
	var sdir := Campaigns.scene_dir(s)
	var mark := {"map": mid, "tokens": ["t-gone"], "regions": ["r-gone"]}
	_overlay(s, func(d: Dictionary) -> void: (d["environment"] as Dictionary)["darkness"] = 0.4)   # a non-empty overlay (an empty one is not written)
	var ov0 := MapOverlay.load_file(sdir)
	ov0[SceneMigration.SETUP_KEY] = mark
	MapOverlay.save_file(sdir, ov0)
	eq(SceneMigration.setup_mark(MapOverlay.load_file(sdir), mid), mark, "(N) fixture: the overlay has the marker")
	await _start(s)
	Play.items.place("sc-red", Vector2(400, 400), "prop")
	check(PlaySceneKeep.keep(), "(N) keep")
	eq(SceneMigration.setup_mark(MapOverlay.load_file(sdir), mid), mark, "(N) the written overlay still has the setup_from marker")
	Play.stop()
