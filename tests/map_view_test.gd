extends Node
## Headless smoke + behaviour tests of MapView with the non-trivial demo document (walls, doors,
## lights, composite torches, tokens, sounds, regions, drawings, fog): build, run frames,
## vision / token visibility, doors, hit-testing, granular updates, fog tools, token drag,
## runtime state export / import, camera math, player viewport, image chunking.

var failures := 0
var view: MapView
var doc: Dictionary
var moved: Array = []
var doors: Array = []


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


## Demo token by its stable key (names are language dependent).
func _tok(key: String) -> Dictionary:
	for t in doc["tokens"]:
		if str(t["id"]) == "demo_" + key:
			return t
	return {}


func _door(a: Vector2) -> Dictionary:
	for w in doc["walls"]:
		if int(w["door"]) != Model.DOOR_NONE and Store.v2(w["points"][0]) == a:
			return w
	return {}


func run() -> void:
	var demo: GDScript = load("res://map/demo/map_demo.gd")
	doc = demo.call("build_doc")
	view = MapView.new()
	view.size = Vector2(1200, 800)
	add_child(view)
	view.token_moved.connect(func(id: String, from: Vector2, to: Vector2) -> void: moved.append([id, from, to]))
	view.door_changed.connect(func(id: String, state: int) -> void: doors.append([id, state]))
	view.set_map(doc)
	await frames(8)
	test_build()
	test_camera()
	test_vision_and_doors()
	test_pick()
	test_updates()
	test_fog()
	test_tokens()
	test_state()
	test_snap_measure()
	await test_player_viewport()
	await test_image_chunks()
	await test_demo_scene()
	await frames(3)
	view.queue_free()
	await frames(2)


func test_build() -> void:
	eq(view.token_ids().size(), 5, "tokens built")
	eq(view.get_map_size(), Vector2(3000, 2000), "map size")
	eq(view.get_cell_px(), 100.0, "cell px")
	var torch_id := str(doc["objects"][0]["id"])
	var torch: MapObject = view.get_item_node("object", torch_id)
	check(torch != null and torch.composite != null, "composite object instantiated")
	eq(torch.composite.lights.size(), 1, "torch light")
	check(view.get_item_node("light", str(doc["lights"][0]["id"])) is MapLight, "map light node")
	check(view.get_item_node("sound", str(doc["sounds"][0]["id"])) is MapSound, "map sound node")
	check(view.get_item_node("drawing", str(doc["drawings"][0]["id"])) is MapDrawing, "drawing node")
	eq(view.get_item_node("drawing", str(doc["drawings"][0]["id"])).visibility_layer, 2, "gm_only drawing is on the GM layer")
	check(view.get_map_world() != get_viewport().world_2d, "map has its own World2D")
	eq(view.get_map_viewport().canvas_cull_mask, MapView.GM_VIEW_MASK, "GM cull mask (wave 11: + the tool layer)")
	check((view.get_map_viewport().canvas_cull_mask & MapView.LAYER_PLAYER) == 0 and not view.is_player_preview(), "GM view: no players-only layer")
	eq(view.overlay.visibility_layer, 2, "overlay is GM only")
	eq(view.wall_segments("sight").size(), 26, "sight segments (closed doors block, open door + window do not)")
	eq(view.wall_segments("move").size(), 27, "move segments (window blocks, open door does not)")
	var dwarf: MapToken = view.get_token_node(str(_tok("borin")["id"]))
	check(dwarf.light != null, "carried token light")
	check(dwarf.is_vision_source() and dwarf.is_listener(), "pc is vision source + listener")
	eq(view.get_listeners().size(), 2, "two listeners")
	var fire: MapSound = view.get_item_node("sound", str(doc["sounds"][0]["id"]))
	check(fire.current_gain() > 0.0, "proximity sound has a gain with a listener in range")
	check(not fire.is_playing(), "no audio in headless mode")


func test_camera() -> void:
	var p := Vector2(1234, 567)
	check(view.screen_to_map(view.map_to_screen(p)).distance_to(p) < 0.01, "screen <-> map round trip")
	check(view.get_view_rect().encloses(view.get_map_rect()), "fit shows the whole map")
	var s := Vector2(300, 200)
	var before := view.screen_to_map(s)
	var z := view.get_zoom()
	view.zoom_at(s, 2.0, false)
	check(absf(view.get_zoom() - z * 2.0) < 0.0001, "zoom factor applied")
	check(view.screen_to_map(s).distance_to(before) < 0.01, "zoom keeps the point under the cursor")
	view.zoom_at(s, 1000.0, false)
	check(view.get_zoom() <= view.zoom_max + 0.0001, "zoom is limited")
	view.zoom_at(s, 0.000001, false)
	check(view.get_zoom() >= view.zoom_min() - 0.0001, "zoom out is limited")
	view.set_view(Vector2(500, 500), 1.0)
	eq(view.get_center(), Vector2(500, 500), "set_view center")
	view.pan_by(Vector2(100, 0))
	eq(view.get_center(), Vector2(400, 500), "pan moves the map with the mouse")
	check(is_equal_approx(view.get_px_size(), 1.0), "px size")
	view.fit(false)
	eq(view.get_center(), Vector2(1500, 1000), "fit centers the map")


func test_vision_and_doors() -> void:
	view.flush_updates()
	check(view.get_visible_polygons().size() >= 2, "vision polygons exist")
	check(view.is_position_visible_to_players(Vector2(650, 700)), "next to the party is visible")
	check(not view.is_position_visible_to_players(Vector2(2200, 850)), "other room is hidden")
	var ogre: MapToken = view.get_token_node(str(_tok("ogre")["id"]))
	check(not ogre.player_visible, "ogre is not visible to players")
	eq(ogre.visibility_layer, 2, "unseen token lives on the GM layer")
	var spy: MapToken = view.get_token_node(str(_tok("spy")["id"]))
	eq(spy.visibility_layer, 2, "hidden token is GM only")
	eq(view.get_token_node(str(_tok("aria")["id"])).visibility_layer, 1, "pc is on the shared layer")
	# door between room A and the corridor
	var door := _door(Vector2(1200, 600))
	var id := str(door["id"])
	check(not view.has_line_of_sight(Vector2(1100, 650), Vector2(1300, 650)), "closed door blocks sight")
	check(view.is_move_blocked(Vector2(1100, 650), Vector2(1300, 650)), "closed door blocks movement")
	var light_segs := view.wall_segments("light").size()
	eq(view.door_at(Vector2(1200, 650)), id, "door icon hit-test")
	eq(view.door_at(Vector2(1000, 650)), "", "no door there")
	eq(view.toggle_door(id), Model.DOOR_OPEN, "toggle opens")
	eq(doors.back(), [id, Model.DOOR_OPEN], "door_changed emitted")
	check(view.has_line_of_sight(Vector2(1100, 650), Vector2(1300, 650)), "open door is transparent")
	eq(view.wall_segments("light").size(), light_segs - 1, "open door no longer blocks light")
	# daylight: the ogre becomes visible through the open door from the corridor
	doc["environment"]["darkness"] = 0.0
	view.update_environment()
	view.move_token(str(_tok("aria")["id"]), Vector2(1300, 650))
	view.flush_updates()
	check(ogre.player_visible, "ogre visible through the open door")
	eq(ogre.visibility_layer, 1, "seen token moves to the shared layer")
	check(view.is_position_visible_to_players(Vector2(2100, 650)), "terrain: the inside is visible (first crossing)")
	check(not view.is_position_visible_to_players(Vector2(2400, 650)), "terrain: behind it is hidden (second crossing)")
	view.move_token(str(_tok("aria")["id"]), Vector2(1100, 650))
	view.move_token(str(_tok("borin")["id"]), Vector2(1100, 650))
	view.flush_updates()
	check(view.is_position_visible_to_players(Vector2(1900, 650)), "looking through the open door")
	view.set_door_state(id, Model.DOOR_LOCKED)
	eq(view.toggle_door(id), Model.DOOR_LOCKED, "locked door does not toggle")
	view.flush_updates()
	check(not view.is_position_visible_to_players(Vector2(1900, 650)), "locking the door blocks the view")
	check(not ogre.player_visible, "closing the door hides the ogre again")
	view.move_token(str(_tok("borin")["id"]), Vector2(700, 750))
	eq(view.toggle_door(id, true), Model.DOOR_OPEN, "force toggles a locked door")
	view.set_door_state(id, Model.DOOR_CLOSED)
	view.move_token(str(_tok("aria")["id"]), Vector2(600, 650))
	doc["environment"]["darkness"] = 0.85
	view.update_environment()
	view.flush_updates()


func test_pick() -> void:
	var aria := str(_tok("aria")["id"])
	eq(view.pick_first(Vector2(610, 660)).get("id", ""), aria, "token is the topmost hit")
	eq(view.token_at(Vector2(610, 660)), aria, "token_at")
	eq(view.token_at(Vector2(1000, 800)), "", "token_at misses")
	var wall_hit := view.pick_first(Vector2(500, 301), ["wall"])
	eq(wall_hit.get("kind", ""), "wall", "wall hit")
	eq(wall_hit.get("vertex", 0), -1, "wall hit away from vertices")
	eq(view.pick_first(Vector2(301, 301), ["wall"]).get("vertex", -1), 2, "wall vertex hit")
	eq(view.pick(Vector2(500, 500), ["wall"]).size(), 0, "no wall in the middle of the room")
	eq(view.pick_first(Vector2(1200, 650), ["door"]).get("kind", ""), "door", "door hit")
	eq(view.pick_first(Vector2(2300, 500), ["light"]).get("id", ""), str(doc["lights"][0]["id"]), "light gizmo hit")
	eq(view.pick_first(Vector2(350, 350), ["sound"]).get("id", ""), str(doc["sounds"][0]["id"]), "sound gizmo hit")
	eq(view.pick_first(Vector2(1350, 650), ["note"]).get("id", ""), str(doc["notes"][0]["id"]), "note hit")
	eq(view.pick_first(Vector2(1700, 400), ["region"]).get("id", ""), str(doc["regions"][0]["id"]), "region hit")
	var crate := str(doc["objects"][3]["id"])
	eq(view.pick_first(Vector2(950, 450), ["object"]).get("id", ""), crate, "object hit")
	eq(view.pick(Vector2(950, 560), ["object"]).size(), 0, "object miss")
	eq(view.item_bounds("object", crate).get_center(), Vector2(950, 450), "object bounds center")
	eq(view.item_outline("object", crate).size(), 4, "object outline")
	# ellipse drawing: outline + translucent fill
	eq(view.pick_first(Vector2(600, 1475), ["drawing"]).get("id", ""), str(doc["drawings"][1]["id"]), "filled drawing hit")
	# locked image + locked / hidden layers
	eq(view.pick(Vector2(2800, 1900), ["image"]).size(), 0, "locked image is skipped")
	eq(view.pick(Vector2(2800, 1900), ["image"], {"include_locked": true}).size(), 1, "include_locked finds it")
	var layer: Dictionary = doc["layers"][1]
	layer["locked"] = true
	eq(view.pick(Vector2(950, 450), ["object"]).size(), 0, "locked layer is skipped")
	layer["locked"] = false
	layer["visible"] = false
	view.update_layers()
	eq(view.pick(Vector2(950, 450), ["object"]).size(), 0, "hidden layer is skipped")
	eq(view.pick(Vector2(950, 450), ["object"], {"include_hidden": true}).size(), 1, "include_hidden finds it")
	layer["visible"] = true
	view.update_layers()
	eq(view.pick(Vector2(950, 450), ["object"]).size(), 1, "layer visible again")
	check(view.get_item_node("object", crate) != null, "objects survive update_layers")
	# marquee
	var in_rect := view.pick_rect(Rect2(500, 600, 300, 200), ["token"])
	eq(in_rect.size(), 2, "marquee finds both PCs")
	eq(view.pick_rect(Rect2(250, 250, 200, 200), ["object", "sound", "wall"]).size(), 3, "marquee: torch + sound + wall")
	eq(view.pick_rect(Rect2(1450, 250, 1200, 800), ["region"]).size(), 1, "marquee encloses the region")


func test_updates() -> void:
	var l := Model.light()
	l["pos"] = [500, 1500]
	doc["lights"].append(l)
	var id := str(l["id"])
	view.add_item("light", id)
	var node: MapLight = view.get_item_node("light", id)
	check(node != null and node.position == Vector2(500, 1500), "added light")
	l["pos"] = [520, 1500]
	l["enabled"] = false
	view.update_item("light", id)
	check(node.position == Vector2(520, 1500) and not node.is_on(), "updated light in place")
	view.set_light_enabled(id, true)
	check(node.is_on(), "set_light_enabled")
	doc["lights"].erase(l)
	view.remove_item("light", id)
	eq(view.get_item_node("light", id), null, "removed light")
	# wall edit
	var w := Model.wall("solid")
	w["points"] = [[400, 500], [400, 900]]
	doc["walls"].append(w)
	view.update_item("wall", str(w["id"]))
	check(not view.has_line_of_sight(Vector2(350, 700), Vector2(450, 700)), "new wall blocks")
	doc["walls"].erase(w)
	view.update_item("wall", str(w["id"]))      # update of an erased item = remove
	check(view.has_line_of_sight(Vector2(350, 700), Vector2(450, 700)), "erased wall no longer blocks")
	# object z order + layer change
	var o := Model.map_object("demo-crate")
	o["pos"] = [960, 460]
	o["z"] = -5
	doc["objects"].append(o)
	view.add_item("object", str(o["id"]))
	eq(view.pick_first(Vector2(955, 455), ["object"]).get("id", ""), str(doc["objects"][3]["id"]), "lower z is below")
	o["z"] = 5
	view.update_item("object", str(o["id"]))
	eq(view.pick_first(Vector2(955, 455), ["object"]).get("id", ""), str(o["id"]), "higher z is on top")
	o["layer"] = "gm"
	view.update_item("object", str(o["id"]))
	eq(view.get_item_node("object", str(o["id"])).get_parent().get_parent().visibility_layer, 2, "moved to the GM-only layer")
	doc["objects"].erase(o)
	view.remove_item("object", str(o["id"]))
	# grid change rebuilds cell-sized things
	doc["grid"]["px"] = 50.0
	view.update_grid()
	eq(view.get_cell_px(), 50.0, "grid px changed")
	eq(view.get_token_node(str(_tok("borin")["id"])).get_diameter_px(), 50.0, "tokens follow the cell size")
	doc["grid"]["px"] = 100.0
	doc["grid"]["type"] = "hex_h"
	view.update_grid()
	doc["grid"]["type"] = "square"
	view.update_grid()
	eq(view.get_cell_px(), 100.0, "grid px restored")
	doc["size"] = [3200, 2000]
	view.update_size()
	eq(view.get_map_size(), Vector2(3200, 2000), "map resized")
	doc["size"] = [3000, 2000]
	view.update_size()


func test_fog() -> void:
	var f := view.fog
	check(f.mask_size().x <= 4096 and f.mask_size() == Vector2i(750, 500), "fog masks at 1/4 resolution")
	check(not f.is_revealed(Vector2(2000, 1400)), "nothing revealed manually yet")
	view.fog_reveal_rect(Rect2(1900, 1300, 500, 400))
	check(f.is_revealed(Vector2(2000, 1400)), "rect revealed")
	check(not f.is_revealed(Vector2(1800, 1400)), "outside the rect stays fogged")
	check(view.is_position_visible_to_players(Vector2(2000, 1400)), "manual reveal counts as visible")
	view.fog_hide_rect(Rect2(1900, 1300, 250, 400))
	check(not f.is_revealed(Vector2(2000, 1400)) and f.is_revealed(Vector2(2300, 1400)), "hide paints fog back")
	view.fog_brush(Vector2(2700, 1500), Vector2(2900, 1500), 60.0)
	check(f.is_revealed(Vector2(2800, 1520)) and not f.is_revealed(Vector2(2800, 1600)), "brush stroke")
	view.fog_brush(Vector2(2800, 1500), Vector2(2800, 1500), 40.0, false)
	check(not f.is_revealed(Vector2(2800, 1510)) and f.is_revealed(Vector2(2710, 1500)), "brush erases")
	view.fog_reveal_polygon(PackedVector2Array([Vector2(100, 1900), Vector2(200, 1900), Vector2(150, 1990)]))
	check(f.is_revealed(Vector2(150, 1930)), "polygon revealed")
	var region: Dictionary = doc["regions"][0]
	view.fog_reveal_region(str(region["id"]))
	check(region["revealed"] and f.is_revealed(Vector2(1700, 400)), "region revealed by id")
	view.flush_updates()
	check(view.get_token_node(str(_tok("ogre")["id"])).player_visible, "token in a revealed region is shown")
	view.fog_reveal_region(str(region["id"]), false)
	check(not region["revealed"] and not f.is_revealed(Vector2(1700, 400)), "region hidden again")
	view.fog_reveal_all()
	check(f.revealed_fraction() > 0.999 and region["revealed"], "reveal all")
	view.fog_reset()
	check(f.revealed_fraction() == 0.0 and not region["revealed"], "reset all")
	# modes
	view.set_fog_mode("manual")
	view.flush_updates()
	check(not view.is_position_visible_to_players(Vector2(650, 700)), "manual mode ignores vision")
	eq(view.get_visible_polygons().size(), 0, "no vision polygons in manual mode")
	view.fog_reveal_rect(Rect2(300, 300, 900, 700))
	check(view.is_position_visible_to_players(Vector2(650, 700)), "manual mode works without vision sources")
	view.set_fog_mode("vision")
	view.flush_updates()
	check(view.is_position_visible_to_players(Vector2(650, 700)), "vision mode sees through the party")
	view.fog_reveal_rect(Rect2(1900, 1300, 500, 400))
	check(not view.is_position_visible_to_players(Vector2(2000, 1400)), "vision mode ignores manual reveals")
	view.set_fog_enabled(false)
	view.flush_updates()
	check(view.is_position_visible_to_players(Vector2(2900, 100)), "fog off: everything visible")
	check(view.get_token_node(str(_tok("ogre")["id"])).player_visible, "fog off: all tokens shown")
	view.set_fog_enabled(true)
	view.set_fog_mode("both")
	view.fog_reset()
	view.flush_updates()
	check(not view.fog_save("user://map_test_fog.png") or FileAccess.file_exists("user://map_test_fog.png"), "fog_save is safe in headless mode")
	check(not view.fog_load("user://does_not_exist.png"), "fog_load of a missing file")
	# a mask saved for THIS map (same mask size) covers the whole map …
	var img := Image.create(f.mask_size().x, f.mask_size().y, false, Image.FORMAT_RGB8)
	img.fill(Color(0, 1, 0))
	f.set_explored_image(img)
	check(f.revealed_fraction() > 0.999, "restoring a mask rebuilds the manual coverage")
	# … an explicit saved map size anchors it top-left (wave 5, review tv-fog finding 6)
	f.set_explored_image(img, view.get_map_size() * 0.5)
	check(f.is_revealed(Vector2(100, 100)) and not f.is_revealed(view.get_map_size() * 0.75), "saved_size anchors the restored mask")
	f.set_explored_image(img)
	view.fog_reset()


func test_tokens() -> void:
	moved.clear()
	var id := str(_tok("borin")["id"])
	var node := view.get_token_node(id)
	var start := node.position
	check(view.begin_token_drag(id), "drag begins")
	eq(view.drag_token(id, Vector2(838, 761)), Vector2(850, 750), "drag snaps to the cell center")
	eq(Store.v2(_tok("borin")["pos"]), start, "dragging does not touch the document")
	check(view.end_token_drag(id), "drag commits")
	eq(Store.v2(_tok("borin")["pos"]), Vector2(850, 750), "document updated on drop")
	eq(moved.size(), 1, "token_moved emitted once")
	eq(moved[0], [id, start, Vector2(850, 750)], "token_moved payload")
	view.begin_token_drag(id)
	view.drag_token(id, Vector2(850, 1350))
	check(not view.end_token_drag(id, true, true), "move through a wall is refused")
	eq(node.position, Vector2(850, 750), "refused move snaps back")
	view.begin_token_drag(id)
	view.drag_token(id, Vector2(450, 450), false)
	eq(node.position, Vector2(450, 450), "free drag without snapping")
	check(not view.end_token_drag(id, false), "cancelled drag")
	eq(node.position, Vector2(850, 750), "cancel restores the position")
	view.move_token(id, start)
	# add / update / remove
	var t := Model.token("Wache Eins")
	t["kind"] = "npc"
	t["pos"] = [1000, 800]
	t["locked"] = true
	view.add_token(t)
	var tid := str(t["id"])
	check(doc["tokens"].has(t) and view.get_token_node(tid) != null, "add_token")
	eq(view.get_token_node(tid).initials(), "WE", "initials")
	check(not view.begin_token_drag(tid), "locked token cannot be dragged")
	eq(view.pick(Vector2(1000, 800), ["token"]).size(), 0, "locked token is not picked")
	t["hidden"] = true
	t["size"] = 2.0
	view.update_token(tid)
	eq(view.get_token_node(tid).visibility_layer, 2, "hidden after update")
	eq(view.get_token_node(tid).get_diameter_px(), 200.0, "size in cells")
	view.remove_token(tid)
	check(not doc["tokens"].has(t) and view.get_token_node(tid) == null, "remove_token")
	view.set_listener(Vector2(350, 350))
	eq(view.get_listeners(), PackedVector2Array([Vector2(350, 350)]), "explicit listener overrides tokens")
	view.clear_listener()
	eq(view.get_listeners().size(), 2, "token listeners again")


func test_state() -> void:
	var door := _door(Vector2(1200, 600))
	var light_id := str(doc["lights"][0]["id"])
	var borin := _tok("borin")
	borin["hp"] = 21
	borin["hp_max"] = 30
	var st := view.export_state()
	eq(st["tokens"].size(), 5, "state: tokens")
	eq(st["doors"].size(), 3, "state: doors")
	eq(st["lights"][light_id], true, "state: light flags")
	eq(st["regions"].size(), 1, "state: regions")
	var json: Variant = JSON.parse_string(JSON.stringify(st))
	check(json is Dictionary, "state survives JSON")
	# change everything …
	var bid := str(borin["id"])
	view.move_token(bid, Vector2(1050, 850))
	borin["hp"] = 3
	borin["conditions"] = ["Prone"]
	view.set_door_state(str(door["id"]), Model.DOOR_OPEN)
	view.set_light_enabled(light_id, false)
	doc["regions"][0]["revealed"] = true
	view.remove_token(str(_tok("goblin")["id"]))
	# … and restore from the JSON round trip
	view.import_state(json)
	view.flush_updates()
	eq(view.token_ids().size(), 5, "state: token list restored")
	var b2 := _tok("borin")
	eq(Store.v2(b2["pos"]), Vector2(700, 750), "state: position restored")
	eq(Store.i(b2["hp"]), 21, "state: hp restored")
	eq(b2["conditions"].size(), 0, "state: conditions restored")
	eq(view.get_token_node(bid).position, Vector2(700, 750), "state: node follows")
	eq(view.get_door_state(str(door["id"])), Model.DOOR_CLOSED, "state: door restored")
	check(not view.has_line_of_sight(Vector2(1100, 650), Vector2(1300, 650)), "state: door blocks again")
	check((view.get_item_node("light", light_id) as MapLight).is_on(), "state: light restored")
	eq(doc["regions"][0]["revealed"], false, "state: region flag restored")
	check(not _tok("goblin").is_empty(), "state: removed token is back")


func test_snap_measure() -> void:
	eq(view.snap(Vector2(149, 151), "full"), Vector2(100, 200), "view.snap")
	eq(view.snap(Vector2(303, 297), "full", true), Vector2(300, 300), "snap to wall vertex")
	view.set_view(Vector2(500, 500), 1.0)
	eq(view.snap(Vector2(1196, 592), "none", true), Vector2(1200, 600), "vertex snapping wins without grid snap")
	eq(view.snap(Vector2(1150, 550), "none", true), Vector2(1150, 550), "no vertex in reach")
	eq(view.snap_center(Vector2(149, 151), 1.0), Vector2(150, 150), "view.snap_center")
	eq(view.measure(Vector2(50, 50), Vector2(350, 250))["text"], "15 ft", "view.measure")
	eq(view.measure_path(PackedVector2Array([Vector2(50, 50), Vector2(350, 50), Vector2(350, 250)]))["cells"], 5.0, "view.measure_path")
	view.fit(false)


func test_player_viewport() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(800, 600)
	add_child(vp)
	var cam := view.attach_player_viewport(vp)
	check(vp.world_2d == view.get_map_world(), "player viewport shares the world")
	eq(vp.canvas_cull_mask, MapView.PLAYER_MASK, "player cull mask")
	check(cam.get_parent() == vp and view.attach_player_viewport(vp) == cam, "one camera per viewport")
	await frames(2)
	cam.fit_rect(view.get_map_rect())
	check(cam.get_view_rect().grow(1.0).encloses(view.get_map_rect()), "player camera fits the map")
	cam.set_view(Vector2(600, 600), 2.0)
	eq(cam.get_view_rect(), Rect2(400, 450, 400, 300), "player camera view rect")
	eq(cam.map_to_screen(Vector2(600, 600)), Vector2(400, 300), "player camera map_to_screen")
	view.set_player_preview(true)
	check(view.is_player_preview(), "player preview on")
	view.set_player_preview(false)
	await frames(2)
	view.detach_player_viewport(vp)
	check(vp.world_2d != view.get_map_world(), "detached viewport gets its own world back")
	vp.queue_free()


func test_image_chunks() -> void:
	var big := Image.create(4100, 2100, false, Image.FORMAT_L8)
	MapAssets.register_texture("test-big", ImageTexture.create_from_image(big))
	var d := Model.map_image("test-big")
	doc["images"].append(d)
	view.add_item("image", str(d["id"]))
	await frames(2)
	var node: MapImage = view.get_item_node("image", str(d["id"]))
	check(node.is_loaded(), "image texture arrived")
	eq(node.chunk_count(), 6, "4100 x 2100 image = 3 x 2 chunks of <= 2048 px")
	eq(node.get_bounds(), Rect2(0, 0, 4100, 2100), "image bounds")
	var missing := Model.map_image("no-such-asset")
	doc["images"].append(missing)
	view.add_item("image", str(missing["id"]))
	await frames(2)
	eq((view.get_item_node("image", str(missing["id"])) as MapImage).chunk_count(), 0, "missing image shows a placeholder")
	doc["images"].erase(d)
	doc["images"].erase(missing)
	view.remove_item("image", str(d["id"]))
	view.remove_item("image", str(missing["id"]))
	MapAssets.unregister("test-big")


func test_demo_scene() -> void:
	var demo: Control = (load("res://map/demo/map_demo.gd") as GDScript).new()
	add_child(demo)
	await frames(5)
	for key: Key in [KEY_RIGHT, KEY_DOWN, KEY_TAB, KEY_T, KEY_F, KEY_F, KEY_R, KEY_L, KEY_P, KEY_P, KEY_H]:
		var e := InputEventKey.new()
		e.keycode = key
		e.pressed = true
		demo.call("_on_map_input", e, Vector2.ZERO)
		await frames(2)
	var dv: MapView = demo.get("view")
	check(dv.get_visible_polygons().size() > 0, "demo scene has vision")
	demo.queue_free()
	await frames(2)
	# empty / minimal documents must not break
	var empty := MapView.new()
	empty.size = Vector2(400, 300)
	add_child(empty)
	await frames(2)
	eq(empty.pick(Vector2(10, 10)).size(), 0, "view without a document")
	empty.set_map({})
	await frames(3)
	eq(empty.get_map_size(), Vector2(3000, 2000), "empty dict is filled with defaults")
	empty.fog_reveal_all()
	empty.set_map(Model.map("Klein", 400, 300), true)
	await frames(3)
	eq(empty.get_map_size(), Vector2(400, 300), "document replaced")
	empty.queue_free()
