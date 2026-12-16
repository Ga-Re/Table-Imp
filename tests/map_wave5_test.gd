extends Node
## Wave 5 map engine: regression tests of the review findings (fog leaks between maps / scenes,
## saved fog size, token light + roofs, darkvision, composite reload, idle camera, tracked worker
## tasks, vision performance helpers) and the new contracts (action menu, composite switches,
## runtime state, token rotation, door snapping / cutting, room merge / subtract, Map bus).
## Headless: pixel checks of the fog live in tests/map_fog_pixel_shot.gd (windowed, tools/shot.sh).

var failures := 0
var view: MapView
var states: Array = []
var requested: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


static func wall(doc: Dictionary, preset: String, pts: Array, id: String) -> Dictionary:
	var w := Model.wall(preset)
	w["points"] = pts
	w["id"] = id
	doc["walls"].append(w)
	return w


static func token(doc: Dictionary, id: String, kind: String, pos: Array) -> Dictionary:
	var t := Model.token(id)
	t["id"] = id
	t["kind"] = kind
	t["pos"] = pos
	doc["tokens"].append(t)
	return t


## Two rooms split by a wall at x = 1000 with a door; PC left, monster right.
static func two_rooms(w: int = 2000, h: int = 1200) -> Dictionary:
	var doc := Model.map("W5", w, h)
	wall(doc, "solid", [[1000, 0], [1000, 550]], "w_top")
	wall(doc, "solid", [[1000, 650], [1000, h]], "w_bot")
	wall(doc, "door", [[1000, 550], [1000, 650]], "door")
	token(doc, "pc", "pc", [500, 600])
	token(doc, "mon", "monster", [1500, 300])
	return doc


static func torch_doc() -> Dictionary:
	var c := Model.composite("Torch")
	var spr := Model.component("sprite")
	var li := Model.component("light")
	var pa := Model.component("particles")
	var so := Model.component("sound")
	so["sound"]["asset_id"] = "w5-fire"
	c["components"] = [spr, li, pa, so]
	return c


func run() -> void:
	states.clear()
	test_tasks_and_assets()
	test_geometry()
	view = MapView.new()
	view.size = Vector2(1200, 800)
	add_child(view)
	view.object_state_changed.connect(func(k: String, id: String) -> void: states.append([k, id]))
	view.action_requested.connect(func(k: String, id: String, a: String, _args: Dictionary) -> void: requested.append([k, id, a]))
	await test_camera_idle()
	await test_fog_between_maps()
	await test_fog_saved_size()
	await test_vision_stamps()
	await test_token_light_and_roofs()
	await test_darkvision()
	await test_switches_and_actions()
	await test_composite_reload()
	await test_runtime_state()
	await test_token_rotation()
	await test_doors_and_rooms()
	test_audio_bus()
	view.queue_free()
	MapTasks.join_all()


# ---------------------------------------------------------------- perf P1 / P3 / P4

func test_tasks_and_assets() -> void:
	var holder := {"n": 0}
	var ids: Array[int] = []
	for i in 4:
		ids.append(MapTasks.spawn(_task.bind(i), "w5 test"))
	MapTasks.join_all()
	eq(MapTasks.pending(), 0, "MapTasks.join_all joins every task")
	holder["n"] = ids.size()
	eq(int(holder["n"]), 4, "tasks spawned")
	var src := FileAccess.get_file_as_string("res://map/map_assets.gd")
	check(not src.contains("WorkerThreadPool.add_task(func"), "no unwaited lambda pool task in MapAssets (P4)")
	check(not src.contains("_add_mipmaps"), "no per-request mipmap regeneration (P3)")
	for f in ["map_mask_layer.gd", "map_cave.gd", "map_textures.gd"]:
		check(not FileAccess.get_file_as_string("res://map/" + f).contains("WorkerThreadPool.add_task"), "%s routes pool tasks through MapTasks" % f)


static func _task(_i: int) -> void:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color.RED)


func test_camera_idle() -> void:
	view.set_map(two_rooms())
	await frames(3)
	check(not view.camera.is_processing_internal(), "GM MapCamera does not process every frame (P1)")
	var vp := SubViewport.new()
	vp.size = Vector2i(320, 200)
	add_child(vp)
	var cam := view.attach_player_viewport(vp)
	await frames(2)
	check(not cam.is_processing_internal(), "player MapCamera does not process every frame (P1)")
	var cp := view.camera.get_parent()
	cp.remove_child(view.camera)
	cp.add_child(view.camera)
	view.camera.make_current()
	await frames(1)
	check(not view.camera.is_processing_internal(), "camera stays idle after re-entering the tree")
	view.detach_player_viewport(vp)
	vp.queue_free()

# ---------------------------------------------------------------- fog blockers 1 + 2, finding 6

func test_fog_between_maps() -> void:
	var a := two_rooms()
	view.set_map(a)
	view.flush_updates()
	view.fog_reveal_rect(Rect2(1200, 100, 400, 400))
	check(view.fog.is_revealed(Vector2(1300, 200)), "manual reveal on map A")
	check(not view.fog.get("_vis_polys").is_empty(), "map A has vision polygons")
	# same size, never played map B: nothing of A may survive (blocker 1)
	var b := two_rooms()
	b["tokens"][0]["pos"] = [200, 200]
	view.set_map(b)
	check(not view.fog.is_revealed(Vector2(1300, 200)), "manual reveal of the previous map is gone (same size)")
	eq(view.fog.revealed_fraction(), 0.0, "revealed fraction 0 on a fresh map")
	check(view.fog.get("_vis_polys").is_empty(), "vision polygons of the previous map dropped on set_map (blocker 2)")
	for op: Dictionary in view.fog.get("_queue"):
		check(not op.has("tex"), "no carried-over explored image queued for the new map")
		check(op.get("blend", "") == "mix", "only the blank fill is queued after set_map")
	view.flush_updates()
	check(not view.is_position_visible_to_players(Vector2(1500, 300)), "right room not visible in map B")
	# different size: no carry-over either
	view.fog_reveal_rect(Rect2(100, 100, 300, 300))
	view.set_map(two_rooms(2600, 1400))
	check(not view.fog.is_revealed(Vector2(200, 200)), "manual reveal does not survive a size change of set_map")
	eq(view.fog.get_map_size(), Vector2(2600, 1400), "fog rebuilt for the new map size")
	# returning to a played scene: loading a mask must not re-stamp stale polygons
	var img := Image.create(view.fog.mask_size().x, view.fog.mask_size().y, false, Image.FORMAT_RGB8)
	view.fog.set_explored_image(img)
	for op2: Dictionary in view.fog.get("_queue"):
		check(not (op2.get("blend", "") == "add" and op2.has("polys")), "set_explored_image queues no vision stamp of its own")
	# update_size() still carries the explored content over (in-editor resize)
	view.fog_reveal_rect(Rect2(0, 0, 400, 400))
	view.get_map()["size"] = [3000, 1400]
	view.update_size()
	check(view.fog.is_revealed(Vector2(200, 200)), "update_size keeps manual reveals")
	await frames(2)


func test_fog_saved_size() -> void:
	view.set_map(two_rooms(2000, 1200))
	var f := view.fog
	# a mask saved for 2000 x 1200 (500 x 300 px), map since enlarged to 4000 x 1200
	view.get_map()["size"] = [4000, 1200]
	view.update_size()
	f.reset()
	var img := Image.create(500, 300, false, Image.FORMAT_RGB8)
	img.fill_rect(Rect2i(25, 25, 50, 50), Color(0, 1, 0))     # manual rect 100..300 px
	f.set_explored_image(img)
	eq(f.saved_map_size(img), Vector2(2000, 1200), "saved map size derived from the mask size")
	check(f.is_revealed(Vector2(200, 200)), "manual reveal restored at its place")
	check(not f.is_revealed(Vector2(500, 200)), "manual reveal not stretched (finding 6)")
	check(not f.is_revealed(Vector2(3000, 600)), "new map area stays unrevealed")
	f.set_explored_image(img, Vector2(4000, 1200))
	check(f.is_revealed(Vector2(500, 200)), "explicit saved size wins")
	await frames(1)


func test_vision_stamps() -> void:
	var doc := two_rooms()
	token(doc, "pc2", "pc", [300, 300])
	view.set_map(doc)
	view.flush_updates()
	eq(view.vision.new_indices().size(), view.vision.polygons().size(), "first compute: every polygon is new")
	eq(view.vision.triangles().size(), view.vision.polygons().size(), "a cached triangulation per polygon")
	var tri: Dictionary = view.vision.triangles()[0]
	check(not (tri.get("indices", PackedInt32Array()) as PackedInt32Array).is_empty(), "visibility polygon triangulated")
	view.move_token("pc", Vector2(520, 620))
	view.flush_updates()
	eq(view.vision.last_recomputed, 1, "only the moved source is recomputed")
	eq(view.vision.new_indices().size(), 1, "only its polygon is stamped again")
	# fan triangulation covers the polygon exactly
	var poly: PackedVector2Array = view.vision.polygons()[0]
	var t2 := MapVision.triangulate(poly, Vector2(520, 620))
	var area := 0.0
	var pts: PackedVector2Array = t2["points"]
	var idx: PackedInt32Array = t2["indices"]
	for i in range(0, idx.size(), 3):
		area += absf((pts[idx[i + 1]] - pts[idx[i]]).cross(pts[idx[i + 2]] - pts[idx[i]])) * 0.5
	check(absf(area - absf(MapGeo.polygon_area(poly))) < 1.0, "fan triangulation area == polygon area")
	# collinear hits on one long wall collapse to its end points
	var segs: Array = []
	for i in 50:
		segs.append({"a": Vector2(100 + i * 10, 100), "b": Vector2(100 + i * 10 + 10, 100), "level": Model.SENSE_NORMAL, "dir": 0, "threshold": 0.0, "wall": "w", "index": i})
	var vp := MapGeo.visibility_polygon(Vector2(350, 400), segs, 0.0, Rect2(0, 0, 800, 800))
	check(vp.size() < 30, "visibility polygon keeps no collinear points (got %d)" % vp.size())
	await frames(1)

# ---------------------------------------------------------------- findings 4, 5, 7

func test_token_light_and_roofs() -> void:
	var doc := two_rooms()
	var mon: Dictionary = doc["tokens"][1]
	mon["light"] = {"bright": 2.0, "dim": 3.0, "color": "#ffffff"}
	view.set_map(doc)
	view.flush_updates()
	var t := view.get_token_node("mon")
	check(not t.player_visible, "monster behind the closed door not visible")
	check(t.light != null and t.light.is_render_off(), "its carried light is not rendered for the players (finding 4)")
	check(t.light.is_on(), "the light still counts as on (vision)")
	view.set_door_state("door", Model.DOOR_OPEN)
	view.move_token("mon", Vector2(1500, 600))
	view.flush_updates()
	await settle_vision()          # package 3: an opened door is computed in the background (the fog may follow)
	check(t.player_visible and not t.light.is_render_off(), "visible monster: light rendered again")
	# roof over the right room hides the monster although it is in line of sight (finding 7)
	var roof := Model.roof("", "rect")
	roof["points"] = [[1000, 0], [2000, 1200]]
	roof["auto_hide"] = true
	doc["roofs"].append(roof)
	view.add_item("roof", str(roof["id"]))
	view.flush_updates()
	check(not view.is_roof_hidden(str(roof["id"])), "roof visible for the players (no PC inside)")
	check(not t.player_visible, "token under a visible roof is hidden from the players")
	check(t.light.is_render_off(), "…and so is its light")
	view.set_roof_hidden(str(roof["id"]), true)
	view.flush_updates()
	check(t.player_visible, "roof hidden by the GM: token visible again")
	await frames(1)


func test_darkvision() -> void:
	var doc := two_rooms()
	doc["environment"]["darkness"] = 1.0
	doc["environment"]["global_light"] = false
	doc["tokens"][0]["vision"]["darkvision"] = 4.0
	view.set_map(doc)
	view.flush_updates()
	var pc := view.get_token_node("pc")
	check(pc.dv_light != null, "darkness: a vision source gets a darkvision light (finding 5)")
	check(is_equal_approx(pc.dv_light.get_radius_px(), 4.0 * view.get_cell_px()), "darkvision light radius = darkvision")
	check(not pc.dv_light.counts_for_vision, "darkvision light is not a vision light")
	check(pc.material == MapView.unshaded_material(), "party tokens are never black")
	check(view.is_position_visible_to_players(Vector2(500 + 350, 600)), "darkvision area visible")
	doc["environment"]["darkness"] = 0.0
	view.update_environment()
	check(pc.dv_light == null, "no darkvision light without darkness")
	await frames(1)

# ---------------------------------------------------------------- §6f switches / actions

func test_switches_and_actions() -> void:
	MapAssets.register_composite("w5-torch", torch_doc())
	var doc := two_rooms()
	doc["environment"]["darkness"] = 1.0
	doc["environment"]["global_light"] = false
	var o := Model.map_object("w5-torch")
	o["id"] = "torch"
	o["pos"] = [400, 300]
	doc["objects"].append(o)
	var l := Model.light()
	l["id"] = "lamp"
	l["pos"] = [1500, 900]
	l["anim"] = {"type": "torch", "speed": 1.0, "intensity": 0.5}
	doc["lights"].append(l)
	var s := Model.sound("w5-fire")
	s["id"] = "snd"
	s["trigger"] = "manual"
	doc["sounds"].append(s)
	var r := Model.region("Right")
	r["id"] = "reg"
	r["points"] = [[1000, 0], [2000, 0], [2000, 1200], [1000, 1200]]
	doc["regions"].append(r)
	var n := Model.map_note("N")
	n["id"] = "note"
	doc["notes"].append(n)
	view.set_map(doc)
	view.flush_updates()
	var obj: MapObject = view.get_item_node("object", "torch")
	var defs := obj.switch_defs()
	eq(defs.size(), 1, "composite without switches: one implicit switch")
	eq(str(defs[0]["id"]), MapComposite.IMPLICIT_SWITCH, "implicit switch id")
	var acts := view.get_actions("object", "torch")
	eq(str(acts[0]["id"]), "switch_off:light", "first object action: extinguish")
	eq(str(acts[0]["label"]), "Extinguish", "English label")
	check(bool(acts[0]["checked"]), "switch is on by default")
	var lit_before := view.is_position_visible_to_players(Vector2(400, 420))
	check(view.run_action("object", "torch", "switch_off:light"), "extinguish runs")
	view.flush_updates()
	var c := obj.composite
	check(not c.lights[0].is_on(), "torch light off")
	check(not c.particles[0].emitting, "torch particles stop")
	check(c.sounds[0].is_switched_off(), "torch sound switched off")
	check(not bool(o["switches"]["light"]), "switch state stored in the object (runtime state)")
	check(states.has(["object", "torch"]), "object_state_changed emitted")
	check(lit_before and not view.is_position_visible_to_players(Vector2(400, 420)), "extinguished torch no longer lights the area for vision")
	eq(str(view.get_actions("object", "torch")[0]["id"]), "switch_on:light", "next action: light it again")
	view.run_action("object", "torch", "switch_on:light")
	check(c.lights[0].is_on() and c.particles[0].emitting, "lit again")
	# declared switches
	var td := torch_doc()
	var sw := Model.composite_switch("Flame")
	sw["id"] = "flame"
	td["switches"] = [sw]
	td["components"][1]["switch"] = "flame"
	MapAssets.register_composite("w5-torch2", td)
	var o2 := Model.map_object("w5-torch2")
	o2["id"] = "torch2"
	doc["objects"].append(o2)
	view.add_item("object", "torch2")
	var a2 := view.get_actions("object", "torch2")
	eq(str(a2[0]["label"]), "Turn Flame off", "declared switch label")
	view.run_action("object", "torch2", "switch_off:flame")
	var c2: MapComposite = (view.get_item_node("object", "torch2") as MapObject).composite
	check(not c2.lights[0].is_on() and c2.particles[0].emitting, "declared switch only affects its components")
	# lights
	eq(str(view.get_actions("light", "lamp")[0]["id"]), "off", "light: off action")
	view.run_action("light", "lamp", "off")
	check(not bool(l["enabled"]), "light switched off")
	view.run_action("light", "lamp", "on")
	var fl := view.get_actions("light", "lamp")
	eq(str(fl[1]["id"]), "flicker_off", "animated light offers flicker off")
	view.run_action("light", "lamp", "flicker_off")
	check(not (view.get_item_node("light", "lamp") as MapLight).is_animated(), "flicker off stops the animation")
	# sound
	eq(str(view.get_actions("sound", "snd")[0]["id"]), "play", "manual sound: play")
	view.run_action("sound", "snd", "play")
	eq(str(view.get_actions("sound", "snd")[0]["id"]), "stop", "playing manual sound: stop")
	check(view.get_actions("sound", "snd").any(func(x: Dictionary) -> bool: return x["id"] == "play_once"), "play once offered")
	# doors
	eq(str(view.get_actions("wall", "door")[0]["id"]), "open", "closed door: open")
	view.run_action("door", "door", "lock")
	eq(view.get_door_state("door"), Model.DOOR_LOCKED, "door locked")
	eq(str(view.get_actions("wall", "door")[0]["id"]), "unlock", "locked door: unlock")
	view.run_action("wall", "door", "unlock")
	view.run_action("wall", "door", "open")
	eq(view.get_door_state("door"), Model.DOOR_OPEN, "door open")
	check(view.get_actions("wall", "w_top").is_empty(), "plain wall: no actions")
	var sec := wall(doc, "secret", [[400, 0], [400, 100]], "sec")
	view.add_item("wall", "sec")
	check(view.get_actions("wall", "sec").any(func(x: Dictionary) -> bool: return x["id"] == "reveal"), "secret door: reveal")
	view.run_action("wall", "sec", "reveal")
	eq(int(sec["door"]), Model.DOOR_DOOR, "revealed secret door is a normal door")
	# region / note / token
	view.run_action("region", "reg", "reveal")
	check(bool(r["revealed"]) and view.fog.is_revealed(Vector2(1500, 600)), "region revealed")
	check(view.run_action("note", "note", "open") and requested.has(["note", "note", "open"]), "note open handed to the view")
	view.run_action("token", "mon", "hide")
	check(view.get_token_node("mon").is_hidden(), "token hidden from players")
	check(not view.run_action("token", "mon", "nope"), "unknown action -> false")
	check(not view.run_action("object", "missing", "hide"), "unknown item -> false")
	var labels := []
	for k in ["object", "light", "sound", "wall", "region", "note", "token"]:
		for x in view.get_actions(k, {"object": "torch", "light": "lamp", "sound": "snd", "wall": "door", "region": "reg", "note": "note", "token": "mon"}[k]):
			labels.append(x["label"])
			check(UI.has_icon(str(x["icon"])), "icon exists: " + str(x["icon"]))
	I18n.setup("de")
	for lb in labels:
		if lb != "Turn Flame off" and lb != "Turn Flame on":
			check(I18n.t(lb) != lb, "German translation for action '%s'" % lb)
	I18n.setup("en")
	await frames(1)


func test_composite_reload() -> void:
	var doc := two_rooms()
	var o := Model.map_object("w5-torch")
	o["id"] = "t"
	doc["objects"].append(o)
	view.set_map(doc)
	view.flush_updates()
	var obj: MapObject = view.get_item_node("object", "t")
	eq(obj.composite.lights.size(), 1, "torch has one light")
	var td := torch_doc()
	td["components"].append(Model.component("light"))
	MapAssets.register_composite("w5-torch", td)
	var lib := get_node_or_null("/root/Library")
	if lib != null and lib.has_signal("item_changed"):
		lib.emit_signal("item_changed", "w5-torch")
	else:
		view.reload_asset("w5-torch")
	eq(obj.composite.lights.size(), 2, "placed composite rebuilt after the asset changed (findings 3 / 8)")
	view.flush_updates()
	MapAssets.register_composite("w5-torch", torch_doc())
	await frames(1)


func test_runtime_state() -> void:
	var doc := two_rooms()
	var o := Model.map_object("w5-torch")
	o["id"] = "t"
	doc["objects"].append(o)
	view.set_map(doc)
	view.flush_updates()
	view.run_action("object", "t", "switch_off:light")
	view.set_token_rotation("pc", 90.0)
	var st := view.get_runtime_state()
	eq(int(st["version"]), 2, "runtime state version 2")
	eq(st["switches"], {"t": {"light": false}}, "switch states exported")
	var copy: Dictionary = JSON.parse_string(JSON.stringify(st))
	var doc2 := two_rooms()
	var o2 := Model.map_object("w5-torch")
	o2["id"] = "t"
	doc2["objects"].append(o2)
	view.set_map(doc2)
	view.flush_updates()
	check((view.get_item_node("object", "t") as MapObject).composite.lights[0].is_on(), "fresh map: torch burns (editor default)")
	view.set_runtime_state(copy)
	view.flush_updates()
	check(not (view.get_item_node("object", "t") as MapObject).composite.lights[0].is_on(), "set_runtime_state restores the extinguished torch")
	eq(view.get_token_node("pc").get_rotation_deg(), 90.0, "token rotation restored")
	await frames(1)


func test_token_rotation() -> void:
	view.set_map(two_rooms())
	var t := view.get_token_node("pc")
	view.set_token_rotation("pc", -90.0)
	eq(Store.f(t.data["rotation"]), 270.0, "rotation normalised to 0..360")
	view.rotate_token("pc", 135.0, false)
	eq(Store.f(t.data["rotation"]), 45.0, "rotate_token adds")
	var spr: Sprite2D = t.get("_sprite")
	check(is_equal_approx(spr.rotation, deg_to_rad(45.0)), "art rotates")
	check(is_equal_approx(t.rotation, 0.0), "token node (name, bars) stays upright")
	view.run_action("token", "pc", "rotate_cw")
	eq(Store.f(t.data["rotation"]), 135.0, "action rotate 90° right")
	await frames(1)

# ---------------------------------------------------------------- §6f doors / rooms

func test_geometry() -> void:
	var g := Model.grid()
	var r := MapGeo.snap_door(Vector2(512, 287), Vector2(690, 301), g)
	eq(r["a"], Vector2(500, 300), "horizontal door start on a vertex")
	eq(r["b"], Vector2(700, 300), "2-cell door end on a vertex")
	r = MapGeo.snap_door(Vector2(1003, 520), Vector2(997, 610), g)
	eq([r["a"], r["b"], r["cells"]], [Vector2(1000, 500), Vector2(1000, 600), 1.0], "short vertical door = 1 cell")
	r = MapGeo.snap_door(Vector2(300, 300), Vector2(305, 302), g)
	eq(Vector2(r["a"]).distance_to(r["b"]), 100.0, "minimum length one cell")
	r = MapGeo.snap_door(Vector2(100, 100), Vector2(290, 290), g)
	eq([r["a"], r["b"]], [Vector2(100, 100), Vector2(300, 300)], "diagonal door")
	var gl := Model.grid()
	gl["type"] = "none"
	eq(MapGeo.snap_door(Vector2(3, 4), Vector2(50, 60), gl)["b"], Vector2(50, 60), "gridless: unchanged")
	# cut_polyline
	var pieces := MapBuild.cut_polyline(PackedVector2Array([Vector2(0, 0), Vector2(400, 0), Vector2(400, 400), Vector2(0, 400)]), true, Vector2(100, 0), Vector2(200, 0))
	eq(pieces.size(), 1, "closed polyline opened at the gap = one piece")
	eq(pieces[0][0], Vector2(200, 0), "piece starts after the gap")
	eq(pieces[0][pieces[0].size() - 1], Vector2(100, 0), "piece ends before the gap")
	eq(MapBuild.cut_polyline(PackedVector2Array([Vector2(0, 0), Vector2(400, 0)]), false, Vector2(100, 50), Vector2(200, 50)).size(), 0, "parallel line: no cut")
	var gone := MapBuild.cut_polyline(PackedVector2Array([Vector2(100, 0), Vector2(200, 0)]), false, Vector2(100, 0), Vector2(200, 0))
	check(gone.size() == 1 and gone[0].is_empty(), "wall entirely inside the gap -> one empty piece")


func _apply(doc: Dictionary, edit: Dictionary) -> void:
	for t in MapBuild.apply_edit(doc, edit):
		view.update_item(str(t["kind"]), str(t["id"]))


func test_doors_and_rooms() -> void:
	var doc := Model.map("Rooms", 2400, 1400)
	token(doc, "pc", "pc", [600, 600])
	view.set_map(doc)
	var cell := view.get_cell_px()
	# two rooms sharing the edge x = 1100 (merge off: the shared wall exists twice)
	_apply(doc, MapBuild.add_room(doc, PackedVector2Array([Vector2(300, 300), Vector2(1100, 1000)]), cell, {"merge": false}))
	_apply(doc, MapBuild.add_room(doc, PackedVector2Array([Vector2(1100, 300), Vector2(1800, 1000)]), cell, {"merge": false}))
	eq(MapBuild.rooms(doc, cell).size(), 2, "two rooms")
	view.flush_updates()
	check(not view.has_line_of_sight(Vector2(600, 650), Vector2(1400, 650)), "rooms closed")
	var room1 := MapBuild.rooms(doc, cell)[0]
	var d := MapGeo.snap_door(Vector2(1100, 560), Vector2(1100, 690), view.get_grid())
	var edit := MapBuild.insert_door_into_wall(doc, str(room1["walls"][0]), d["a"], d["b"])
	check(not edit.is_empty(), "door inserted")
	_apply(doc, edit)
	var door_id := str(edit["door"]["id"])
	eq(doc["walls"].filter(func(w: Dictionary) -> bool: return int(w["door"]) != 0).size(), 1, "exactly one door")
	view.set_door_state(door_id, Model.DOOR_OPEN)
	view.flush_updates()
	check(view.has_line_of_sight(Vector2(600, 650), Vector2(1400, 650)), "door in the SHARED wall opens the line of sight (editor finding 1)")
	view.set_door_state(door_id, Model.DOOR_CLOSED)
	view.flush_updates()
	check(not view.has_line_of_sight(Vector2(600, 650), Vector2(1400, 650)), "closed door blocks again")
	check(MapBuild.insert_door_into_wall(doc, "", d["a"], d["b"]).is_empty(), "no second door on the same spot")
	# wall art got a gap too
	var art_gap := true
	for p in doc["paths"]:
		var pts := Store.points(p["points"])
		for i in pts.size() - 1:
			if MapGeo.segments_overlap(pts[i], pts[i + 1], d["a"], d["b"], 2.0, 10.0):
				art_gap = false
	check(art_gap, "wall art paths are cut at the door")
	# merge both rooms: the door is interior now -> gone; one outline with 4 corners
	var groups: Array = []
	for r in MapBuild.rooms(doc, cell):
		groups.append(r["group"])
	_apply(doc, MapBuild.merge_rooms(doc, groups, cell))
	var rooms := MapBuild.rooms(doc, cell)
	eq(rooms.size(), 1, "merged into one room")
	eq((rooms[0]["outline"] as PackedVector2Array).size(), 4, "merged outline is a clean rectangle")
	eq(doc["walls"].filter(func(w: Dictionary) -> bool: return int(w["door"]) != 0).size(), 0, "interior door removed")
	eq(doc["walls"].size(), 1, "one wall around the merged room")
	view.flush_updates()
	check(view.has_line_of_sight(Vector2(600, 650), Vector2(1400, 650)), "interior wall removed: line of sight")
	# a door on the outer wall survives a merge with a third room drawn next to it
	var ow := str(MapBuild.rooms(doc, cell)[0]["walls"][0])
	var d2 := MapGeo.snap_door(Vector2(700, 300), Vector2(800, 300), view.get_grid())
	var e2 := MapBuild.insert_door_into_wall(doc, ow, d2["a"], d2["b"])
	_apply(doc, e2)
	var outer_door := str(e2["door"]["id"])
	_apply(doc, MapBuild.add_room(doc, PackedVector2Array([Vector2(1800, 500), Vector2(2200, 800)]), cell))
	eq(MapBuild.rooms(doc, cell).size(), 1, "touching new room merged automatically")
	check(doc["walls"].any(func(w: Dictionary) -> bool: return str(w["id"]) == outer_door), "door on the outline kept with its id")
	view.flush_updates()
	view.set_door_state(outer_door, Model.DOOR_OPEN)
	view.flush_updates()
	check(view.has_line_of_sight(Vector2(750, 400), Vector2(750, 150)), "kept door still opens the line of sight")
	# subtract a notch
	var g := str(MapBuild.rooms(doc, cell)[0]["group"])
	_apply(doc, MapBuild.subtract(doc, g, MapGeo.rect_polygon(Rect2(300, 300, 200, 200)), cell))
	var after := MapBuild.rooms(doc, cell)
	eq(after.size(), 1, "subtract keeps one room")
	check(not Geometry2D.is_point_in_polygon(Vector2(400, 400), after[0]["outline"]), "subtracted area outside the floor")
	view.flush_updates()
	check(not view.has_line_of_sight(Vector2(600, 600), Vector2(400, 400)), "new wall along the notch")
	await frames(1)


func test_audio_bus() -> void:
	MapAudio.ensure_buses()
	check(AudioServer.get_bus_index(&"Map") >= 0, "Map bus exists")
	eq(MapAudio.output_bus(), &"Map", "emitters play on the Map bus")
	var j := AudioServer.get_bus_index(MapAudio.BUS_MUFFLED)
	eq(AudioServer.get_bus_send(j), &"Map", "muffled bus sends to Map")


## Wait for background vision results (package 3: opening a door is computed off the main thread).
func settle_vision() -> void:
	for i in 30:
		await get_tree().process_frame
		if not view.vision.busy():
			break
	view.flush_updates()
