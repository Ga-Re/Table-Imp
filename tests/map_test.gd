extends Node
## Map engine logic tests (no view): wall -> segment conversion, visibility polygons (room with
## door, one-way wall, terrain walls, proximity), vision caching + darkness, snapping,
## measurement, sound gain / occlusion, light textures, composite instantiation.

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func near(a: float, b: float, tol: float, msg: String) -> void:
	if absf(a - b) > tol:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s ± %s" % [msg, a, b, tol])


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func run() -> void:
	test_segments()
	test_room_with_door()
	test_one_way()
	test_limited_and_proximity()
	test_radius()
	test_vision_cache_and_darkness()
	test_snapping()
	test_measure()
	test_sound_gain()
	test_light_textures()
	await test_composite()
	test_i18n()


func _wall(preset: String, pts: Array, closed: bool = false) -> Dictionary:
	var w := Model.wall(preset)
	w["points"] = pts
	w["closed"] = closed
	return w


func _room(door_state: int) -> Array:
	var door := _wall("door", [[1000, 400], [1000, 600]])
	door["door_state"] = door_state
	return [_wall("solid", [[1000, 400], [1000, 0], [0, 0], [0, 1000], [1000, 1000], [1000, 600]]), door]


func test_segments() -> void:
	var walls := [_wall("solid", [[0, 0], [100, 0], [100, 100]])]
	eq(MapGeo.wall_segments(walls, "sight").size(), 2, "open polyline: n-1 segments")
	walls = [_wall("solid", [[0, 0], [100, 0], [100, 100]], true)]
	eq(MapGeo.wall_segments(walls, "sight").size(), 3, "closed polyline: n segments")
	var win := _wall("window", [[0, 0], [100, 0]])
	eq(MapGeo.wall_segments([win], "sight").size(), 0, "window does not block sight")
	eq(MapGeo.wall_segments([win], "light").size(), 0, "window does not block light")
	eq(MapGeo.wall_segments([win], "move").size(), 1, "window blocks movement")
	eq(MapGeo.wall_segments([win], "sound").size(), 1, "window blocks sound")
	var door := _wall("door", [[0, 0], [100, 0]])
	eq(MapGeo.wall_segments([door], "sight").size(), 1, "closed door blocks")
	door["door_state"] = Model.DOOR_OPEN
	eq(MapGeo.wall_segments([door], "sight").size(), 0, "open door is transparent")
	eq(MapGeo.wall_segments([door], "sound").size(), 0, "open door lets sound through")
	door["door_state"] = Model.DOOR_LOCKED
	eq(MapGeo.wall_segments([door], "move").size(), 1, "locked door blocks")
	var seg: Dictionary = MapGeo.wall_segments([_wall("solid", [[0, 0], [100, 0]])], "sight", 50.0)[0]
	eq(seg["a"], Vector2(0, 0), "segment a")
	eq(seg["b"], Vector2(100, 0), "segment b")
	eq(seg["level"], Model.SENSE_NORMAL, "segment level")
	eq(MapGeo.wall_segments([_wall("solid", [[0, 0], [0, 0]])], "sight").size(), 0, "zero-length segments are dropped")


func test_room_with_door() -> void:
	var bounds := Rect2(-500, -500, 3000, 2000)
	var origin := Vector2(500, 500)
	var closed := MapGeo.visibility_polygon(origin, MapGeo.wall_segments(_room(Model.DOOR_CLOSED), "sight"), 0.0, bounds)
	check(closed.size() >= 4, "closed room polygon exists")
	near(absf(MapGeo.polygon_area(closed)), 1000000.0, 12000.0, "closed room: visible area = room area")
	check(Geometry2D.is_point_in_polygon(Vector2(900, 500), closed), "inside room is visible")
	check(Geometry2D.is_point_in_polygon(Vector2(30, 970), closed), "room corner is visible")
	check(not Geometry2D.is_point_in_polygon(Vector2(1500, 500), closed), "behind closed door is hidden")
	var open := MapGeo.visibility_polygon(origin, MapGeo.wall_segments(_room(Model.DOOR_OPEN), "sight"), 0.0, bounds)
	check(Geometry2D.is_point_in_polygon(Vector2(1500, 500), open), "through open door is visible")
	check(Geometry2D.is_point_in_polygon(Vector2(2000, 300), open), "door cone widens with distance")
	check(not Geometry2D.is_point_in_polygon(Vector2(1500, 100), open), "beside the door stays hidden")
	check(absf(MapGeo.polygon_area(open)) > 1100000.0, "open door adds visible area")
	var segs := MapGeo.wall_segments(_room(Model.DOOR_CLOSED), "sight")
	check(not MapGeo.has_line_of_sight(origin, Vector2(1500, 500), segs), "LOS blocked by closed door")
	check(MapGeo.has_line_of_sight(origin, Vector2(900, 900), segs), "LOS inside room")


func test_one_way() -> void:
	var w := _wall("solid", [[0, -500], [0, 500]])
	w["dir"] = Model.DIR_LEFT
	var segs := MapGeo.wall_segments([w], "sight")
	var west := Vector2(-300, 0)
	var east := Vector2(300, 0)
	check(MapGeo.has_line_of_sight(west, east, segs), "one-way wall: transparent from the open side")
	check(not MapGeo.has_line_of_sight(east, west, segs), "one-way wall: blocks from the other side")
	check(Geometry2D.is_point_in_polygon(east, MapGeo.visibility_polygon(west, segs, 1000.0)), "one-way polygon sees through")
	check(not Geometry2D.is_point_in_polygon(west, MapGeo.visibility_polygon(east, segs, 1000.0)), "one-way polygon blocked")
	w["dir"] = Model.DIR_RIGHT
	segs = MapGeo.wall_segments([w], "sight")
	check(not MapGeo.has_line_of_sight(west, east, segs), "DIR_RIGHT flips the blocked side")
	check(MapGeo.has_line_of_sight(east, west, segs), "DIR_RIGHT flips the open side")


func test_limited_and_proximity() -> void:
	var walls := [_wall("terrain", [[100, -2000], [100, 2000]]), _wall("terrain", [[200, -2000], [200, 2000]])]
	var segs := MapGeo.wall_segments(walls, "sight")
	var poly := MapGeo.visibility_polygon(Vector2.ZERO, segs, 500.0)
	check(Geometry2D.is_point_in_polygon(Vector2(150, 0), poly), "terrain: visible behind the first wall")
	check(not Geometry2D.is_point_in_polygon(Vector2(250, 0), poly), "terrain: blocked at the second crossing")
	check(Geometry2D.is_point_in_polygon(Vector2(-300, 0), poly), "terrain: free direction unaffected")
	check(MapGeo.has_line_of_sight(Vector2.ZERO, Vector2(150, 0), segs), "LOS through one terrain wall")
	check(not MapGeo.has_line_of_sight(Vector2.ZERO, Vector2(250, 0), segs), "no LOS through two terrain walls")
	var prox := _wall("solid", [[0, -500], [0, 500]])
	prox["sight"] = Model.SENSE_PROXIMITY
	prox["threshold"] = 2.0
	var ps := MapGeo.wall_segments([prox], "sight", 100.0)
	check(MapGeo.has_line_of_sight(Vector2(-100, 0), Vector2(300, 0), ps), "proximity wall is transparent when close")
	check(not MapGeo.has_line_of_sight(Vector2(-500, 0), Vector2(300, 0), ps), "proximity wall blocks from afar")
	prox["sight"] = Model.SENSE_DISTANCE
	ps = MapGeo.wall_segments([prox], "sight", 100.0)
	check(not MapGeo.has_line_of_sight(Vector2(-100, 0), Vector2(300, 0), ps), "distance wall blocks when close")
	check(MapGeo.has_line_of_sight(Vector2(-500, 0), Vector2(300, 0), ps), "distance wall is transparent from afar")


func test_radius() -> void:
	var empty: Array[Dictionary] = []
	var poly := MapGeo.visibility_polygon(Vector2(100, 100), empty, 300.0)
	near(absf(MapGeo.polygon_area(poly)), PI * 300.0 * 300.0, PI * 300.0 * 300.0 * 0.02, "range circle area")
	check(not Geometry2D.is_point_in_polygon(Vector2(100, 450), poly), "outside range is hidden")
	var unlimited := MapGeo.visibility_polygon(Vector2(100, 100), empty, 0.0, Rect2(0, 0, 1000, 800))
	check(absf(MapGeo.polygon_area(unlimited)) >= 800000.0, "unlimited range covers the map bounds")


func test_vision_cache_and_darkness() -> void:
	var v := MapVision.new()
	var segs := MapGeo.wall_segments(_room(Model.DOOR_CLOSED), "sight")
	v.set_walls(segs, segs)
	var bounds := Rect2(-500, -500, 3000, 2000)
	var src := [{"id": "a", "pos": Vector2(500, 500), "range": 0.0, "darkvision": 0.0}]
	var polys := v.compute(src, [], bounds, false, 100.0)
	eq(polys.size(), 1, "one polygon per source without darkness")
	eq(v.last_recomputed, 1, "first compute")
	v.compute(src, [], bounds, false, 100.0)
	eq(v.last_recomputed, 0, "unchanged input is served from the cache")
	src[0]["pos"] = Vector2(520, 500)
	v.compute(src, [], bounds, false, 100.0)
	eq(v.last_recomputed, 1, "moved source is recomputed")
	v.set_walls(segs, segs)
	v.compute(src, [], bounds, false, 100.0)
	eq(v.last_recomputed, 1, "wall change invalidates")
	check(v.is_visible(Vector2(900, 900)), "is_visible inside")
	check(not v.is_visible(Vector2(1500, 500)), "is_visible behind door")
	# darkness: only lit areas, darkvision and the immediate surroundings
	src[0]["pos"] = Vector2(500, 500)
	var lights := [{"key": "l1", "pos": Vector2(800, 500), "radius": 150.0, "angle": 360.0, "rotation": 0.0}]
	v.compute(src, lights, bounds, true, 100.0)
	check(v.is_visible(Vector2(800, 500)), "darkness: lit area is visible")
	check(v.is_visible(Vector2(530, 500)), "darkness: token sees its own square")
	check(not v.is_visible(Vector2(500, 850)), "darkness: unlit area is hidden")
	check(not v.is_visible(Vector2(1500, 500)), "darkness: walls still block")
	src[0]["darkvision"] = 400.0
	v.compute(src, lights, bounds, true, 100.0)
	check(v.is_visible(Vector2(500, 850)), "darkvision reveals nearby darkness")
	check(not v.is_visible(Vector2(60, 60)), "darkvision has a range")
	eq(v.polygons_of("a").size(), 2, "polygons_of: darkvision circle + one light")
	v.compute([], [], bounds, false, 100.0)
	eq(v.polygons().size(), 0, "no sources, no polygons")


func test_snapping() -> void:
	var g := Model.grid()
	eq(MapGeo.snap_point(Vector2(149, 151), g, "full"), Vector2(100, 200), "full snap = cell corners")
	eq(MapGeo.snap_point(Vector2(149, 151), g, "half"), Vector2(150, 150), "half snap")
	eq(MapGeo.snap_point(Vector2(112, 88), g, "quarter"), Vector2(100, 100), "quarter snap")
	eq(MapGeo.snap_point(Vector2(149, 151), g, "none"), Vector2(149, 151), "no snap")
	eq(MapGeo.snap_point(Vector2(149, 151), g), Vector2(150, 150), "default mode comes from grid.snap")
	g["offset"] = [10.0, 10.0]
	eq(MapGeo.snap_point(Vector2(149, 151), g, "full"), Vector2(110, 110), "offset is honored")
	g["offset"] = [0.0, 0.0]
	eq(MapGeo.snap_center(Vector2(149, 151), g, 1.0), Vector2(150, 150), "1-cell footprint sits in the cell center")
	eq(MapGeo.snap_center(Vector2(149, 151), g, 2.0), Vector2(100, 200), "2-cell footprint sits on a corner")
	eq(MapGeo.snap_center(Vector2(149, 151), g, 0.5), Vector2(125, 175), "tiny footprint sits in a quarter cell")
	eq(MapGeo.cell_of(Vector2(250, 399), g), Vector2i(2, 3), "square cell_of")
	eq(MapGeo.cell_center(Vector2i(2, 3), g), Vector2(250, 350), "square cell_center")
	for type: String in ["hex_h", "hex_v"]:
		var h := Model.grid()
		h["type"] = type
		for p: Vector2 in [Vector2(333, 271), Vector2(12, 950), Vector2(801, 77)]:
			var cell := MapGeo.cell_of(p, h)
			var c := MapGeo.cell_center(cell, h)
			check(c.distance_to(p) <= 100.0 * MapGeo.HEX_R + 0.01, "%s: point lies in its hex" % type)
			eq(MapGeo.cell_of(c, h), cell, "%s: center maps back to its cell" % type)
			eq(MapGeo.snap_point(p, h, "full"), c, "%s: full snap = hex center" % type)
			var corner := MapGeo.snap_point(c + Vector2(40, 30), h, "half")
			check(corner == c or absf(corner.distance_to(c) - 100.0 * MapGeo.HEX_R) < 0.01, "%s: half snap = center or corner" % type)
	var n := Model.grid()
	n["type"] = "none"
	eq(MapGeo.snap_point(Vector2(149, 151), n, "full"), Vector2(149, 151), "gridless maps never snap")
	var walls := [_wall("solid", [[0, 0], [100, 0]])]
	var hit := MapGeo.snap_to_vertices(Vector2(96, 5), walls, 10.0)
	check(hit["found"] and hit["pos"] == Vector2(100, 0) and hit["index"] == 1, "snap to wall vertex")
	check(not MapGeo.snap_to_vertices(Vector2(50, 30), walls, 10.0)["found"], "no vertex in reach")
	check(not MapGeo.snap_to_vertices(Vector2(96, 5), walls, 10.0, str(walls[0]["id"]))["found"], "excluded wall is skipped")


func test_measure() -> void:
	var g := Model.grid()
	var a := Vector2(50, 50)
	var b := Vector2(350, 250)
	var m := MapGeo.measure(a, b, g)
	eq(m["cells"], 3.0, "chebyshev cells")
	eq(m["units"], 15.0, "5 ft per cell")
	eq(m["text"], "15 ft", "distance text")
	eq(MapGeo.measure(a, b, g, "manhattan")["cells"], 5.0, "manhattan")
	eq(MapGeo.measure(a, b, g, "alternating")["cells"], 4.0, "5-10-5 diagonals")
	near(MapGeo.measure(a, b, g, "euclidean")["cells"], sqrt(13.0), 0.001, "euclidean")
	eq(MapGeo.measure_path(PackedVector2Array([a, Vector2(350, 50), Vector2(350, 250)]), g)["cells"], 5.0, "path with waypoint")
	eq(MapGeo.measure(a, a, g)["cells"], 0.0, "zero distance")
	g["units_per_cell"] = 1.5
	g["unit"] = "m"
	eq(MapGeo.measure(a, b, g)["text"], "4.5 m", "metric text (English decimal point)")
	eq(MapGeo.hex_distance(Vector2i(0, 0), Vector2i(2, 0), "hex_h"), 2, "hex distance along a row")
	eq(MapGeo.hex_distance(Vector2i(0, 0), Vector2i(0, 2), "hex_h"), 2, "hex distance across rows")
	eq(MapGeo.hex_distance(Vector2i(0, 0), Vector2i(1, 1), "hex_h"), 2, "hex_h offset neighbour of a neighbour")
	eq(MapGeo.hex_distance(Vector2i(0, 0), Vector2i(0, 1), "hex_h"), 1, "hex neighbour")
	var h := Model.grid()
	h["type"] = "hex_h"
	eq(MapGeo.measure(MapGeo.cell_center(Vector2i(0, 0), h), MapGeo.cell_center(Vector2i(3, 0), h), h)["cells"], 3.0, "hex measure")
	var n := Model.grid()
	n["type"] = "none"
	near(MapGeo.measure(Vector2.ZERO, Vector2(300, 400), n)["cells"], 5.0, 0.001, "gridless = euclidean")


func test_sound_gain() -> void:
	var s := Model.sound("x")
	s["volume"] = 0.8
	var none: Array[Dictionary] = []
	var at := PackedVector2Array([Vector2(0, 0)])
	near(MapSound.gain_for(s, Vector2.ZERO, 600.0, at, none)["gain"], 0.8, 0.001, "full volume at the emitter")
	var mid: float = MapSound.gain_for(s, Vector2.ZERO, 600.0, PackedVector2Array([Vector2(300, 0)]), none)["gain"]
	check(mid > 0.1 and mid < 0.8, "falloff with distance")
	eq(MapSound.gain_for(s, Vector2.ZERO, 600.0, PackedVector2Array([Vector2(700, 0)]), none)["gain"], 0.0, "silent outside the radius")
	eq(MapSound.gain_for(s, Vector2.ZERO, 600.0, PackedVector2Array(), none)["gain"], 0.0, "silent without listeners")
	var best: float = MapSound.gain_for(s, Vector2.ZERO, 600.0, PackedVector2Array([Vector2(500, 0), Vector2(300, 0)]), none)["gain"]
	near(best, mid, 0.0001, "nearest listener wins")
	var segs := MapGeo.wall_segments([_wall("solid", [[150, -500], [150, 500]])], "sound")
	var occ := MapSound.gain_for(s, Vector2.ZERO, 600.0, PackedVector2Array([Vector2(300, 0)]), segs)
	check(occ["muffled"], "wall muffles")
	check(occ["gain"] < mid * 0.6, "wall lowers the volume")
	s["walls"] = false
	check(not MapSound.gain_for(s, Vector2.ZERO, 600.0, PackedVector2Array([Vector2(300, 0)]), segs)["muffled"], "walls = false ignores occlusion")
	s["easing"] = false
	near(MapSound.gain_for(s, Vector2.ZERO, 600.0, PackedVector2Array([Vector2(500, 0)]), none)["gain"], 0.8, 0.001, "no easing = constant")
	s["trigger"] = "always"
	near(MapSound.gain_for(s, Vector2.ZERO, 600.0, PackedVector2Array(), none)["gain"], 0.8, 0.001, "always plays without listeners")
	s["enabled"] = false
	eq(MapSound.gain_for(s, Vector2.ZERO, 600.0, at, none)["gain"], 0.0, "disabled is silent")


func test_light_textures() -> void:
	var a := MapLight.texture_for(0.5, 360.0)
	check(a != null and a == MapLight.texture_for(0.51, 360.0), "radial textures are cached per ratio bucket")
	var c := MapLight.texture_for(0.5, 90.0)
	check(c != null and c != a, "cone texture differs")
	check(c == MapLight.texture_for(0.5, 91.0), "cone textures are cached per angle bucket")
	near(MapLight._profile(0.0, 0.5), 1.0, 0.001, "full brightness at the source")
	check(MapLight._profile(0.75, 0.5) < 0.6 and MapLight._profile(0.75, 0.5) > 0.0, "dim ring is darker")
	eq(MapLight._profile(1.0, 0.5), 0.0, "dark at the dim radius")


func test_composite() -> void:
	var doc := Model.composite("Test")
	doc["size"] = [2.0, 1.0]
	var sprite := Model.component("sprite")
	sprite["sprite"]["anim"] = {"type": "bob", "speed": 1.0, "amount": 0.3}
	sprite["pos"] = [0.5, 0.0]
	var light := Model.component("light")
	var sound := Model.component("sound")
	var occ := Model.component("occluder")
	doc["components"] = [sprite, light, sound, occ]
	for preset: String in MapComposite.PARTICLE_PRESETS:
		var p := Model.component("particles")
		p["particles"]["preset"] = preset
		doc["components"].append(p)
	var hidden := Model.component("sprite")
	hidden["visible"] = false
	doc["components"].append(hidden)
	var c := MapComposite.new()
	add_child(c)
	c.setup(doc, 128.0)
	eq(c.lights.size(), 1, "light component")
	eq(c.sounds.size(), 1, "sound component")
	eq(c.occluders.size(), 1, "occluder component")
	eq(c.particles.size(), 7, "one emitter per particle preset")
	eq(c.get_child_count(), doc["components"].size(), "one holder per component")
	eq(c.get_bounds(), Rect2(-128, -64, 256, 128), "footprint in px")
	check(c.component_node(str(sprite["id"])) != null, "component_node lookup")
	eq(c.component_node(str(sprite["id"])).position, Vector2(64, 0), "component position in cells -> px")
	check(not c.component_node(str(hidden["id"])).visible, "invisible component")
	near(c.lights[0].get_radius_px(), 8.0 * 128.0, 0.01, "light radius from cells")
	eq(c.occluders[0].occluder.polygon.size(), 4, "occluder polygon")
	check(c.is_animated(), "torch light + bob + particles animate")
	c.advance(1.25)
	c.advance(2.5)
	c.standalone = true
	c.set_listener(c.to_global(Vector2(40, 0)))
	await get_tree().process_frame
	await get_tree().process_frame
	check(not c.sounds[0].is_playing(), "nothing plays in headless mode")
	c.clear_listener()
	c.enable_particles = false
	c.rebuild()
	eq(c.particles.size(), 0, "particles can be switched off")
	c.standalone = false
	c.setup(Model.composite("Empty"), 100.0)
	eq(c.get_child_count(), 0, "empty composite")
	check(not c.is_animated(), "empty composite is static")
	c.queue_free()


## German catalog of the map engine: representative keys, const label tables, number format.
func test_i18n() -> void:
	eq(I18n.t(MapItems.LABELS["shape"]), "Floor shape", "English is the source language")
	eq(MapGeo.format_distance(4.5, "m"), "4.5 m", "English decimal point")
	I18n.setup("de")
	eq(I18n.t(MapItems.LABELS["shape"]), "Bodenfläche", "de: item kind label")
	eq(I18n.t(MapItems.PLURALS["water"]), "Wasserflächen", "de: item kind plural")
	eq(I18n.t(MapTextures.label("cobblestone")), "Kopfsteinpflaster", "de: built-in texture label")
	eq(I18n.t("Image missing"), "Bild fehlt", "de: placeholder text")
	eq(I18n.t("Objects"), "Objekte", "de: fallback layer name")
	eq(MapGeo.format_distance(4.5, "m"), "4,5 m", "de: decimal comma")
	eq(MapGeo.format_distance(15.0, "ft"), "15 ft", "de: whole numbers unchanged")
	var keys := PackedStringArray()
	for k: String in MapTextures.BUILTIN:
		keys.append(MapTextures.label(k))
	for k: String in MapItems.LABELS:
		keys.append(str(MapItems.LABELS[k]))
		keys.append(str(MapItems.PLURALS[k]))
	eq(I18n.missing("de", keys).size(), 0, "de: every texture / item label is translated: %s" % str(I18n.missing("de", keys)))
	var demo: GDScript = load("res://map/demo/map_demo.gd")
	eq(str(demo.call("build_doc")["name"]), "Demo-Gewölbe", "de: demo content is created in the active language")
	I18n.setup("en")
	eq(str(demo.call("build_doc")["name"]), "Demo vault", "en: demo content")
	eq(I18n.t(MapTextures.label("cobblestone")), "Cobblestone", "back to English")
