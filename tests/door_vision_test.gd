extends Node
## Package 3, tasks 3 + 4: a door changes only its own wall pieces and the sight of the sources it can reach; the result
## always equals a full recomputation. Task 4: opening is computed in the background (the fog may follow), closing
## darkens at once – nobody sees through a closed door, not for one frame.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/door_vision_test.gd

var failures := 0
const COLS := 10
const ROWS := 6
const W := 6000.0
const H := 3900.0
const STEP := 30.0          # wall polylines with a point every 30 px: ≈ 2 800 sight segments


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await _case("square", false)
	await _case("iso", false)
	if has_method("_task4"):
		await call("_task4")
	await _two_doors()
	await _dark("far")
	await _dark("spill")


## A map of COLS × ROWS rooms. Every inner vertical wall has a door in each room row; the horizontal walls are closed.
static func build_doc(grid_type: String, crowd: bool = false) -> Dictionary:
	var doc := Model.map("Doors", int(W), int(H))
	doc["grid"]["type"] = grid_type
	doc["environment"]["darkness"] = 0.0
	doc["fog"]["mode"] = "vision"
	var walls: Array = []
	var cw := W / COLS
	var rh := H / ROWS
	for r in ROWS + 1:
		walls.append(_line(Vector2(0, r * rh), Vector2(W, r * rh)))
	for c in COLS + 1:
		var x := c * cw
		if c == 0 or c == COLS:
			walls.append(_line(Vector2(x, 0), Vector2(x, H)))
			continue
		for r in ROWS:
			var y0 := r * rh
			var mid := y0 + rh * 0.5
			walls.append(_line(Vector2(x, y0), Vector2(x, mid - 60)))
			walls.append(_line(Vector2(x, mid + 60), Vector2(x, y0 + rh)))
			var d := Model.wall("door")
			d["points"] = [[x, mid - 60], [x, mid + 60]]
			d["door_state"] = Model.DOOR_CLOSED
			walls.append(d)
	doc["walls"] = walls
	var tokens: Array = []
	for i in 6:
		var t := Model.token("PC %d" % i)
		t["kind"] = "pc"
		# rooms (1,1) (4,1) (7,1) (2,4) (5,4) (8,4): middle of the room
		var cr: Array = [[1, 1], [4, 1], [7, 1], [2, 4], [5, 4], [8, 4]][i]
		t["pos"] = [(cr[0] + 0.5) * cw, (cr[1] + 0.5) * rh]
		if crowd:
			# the whole party in room (1,1): a door of that room reaches all six sources
			t["pos"] = [(1.2 + 0.12 * i) * cw, (1.3 + 0.08 * i) * rh]
		tokens.append(t)
	var ogre := Model.token("Ogre")
	ogre["kind"] = "monster"
	ogre["pos"] = [2.5 * cw, 1.5 * rh]          # the room right of PC 0
	ogre["id"] = "ogre"
	tokens.append(ogre)
	doc["tokens"] = tokens
	return doc


static func _line(a: Vector2, b: Vector2) -> Dictionary:
	var w := Model.wall("solid")
	var pts: Array = []
	var n := maxi(1, int(a.distance_to(b) / STEP))
	for i in n + 1:
		var p := a.lerp(b, float(i) / n)
		pts.append([p.x, p.y])
	w["points"] = pts
	return w


## The door between room (c-1, r) and (c, r).
static func door_id(doc: Dictionary, c: int, r: int) -> String:
	var x := c * W / COLS
	var mid := (r + 0.5) * H / ROWS
	for w: Dictionary in doc["walls"]:
		if int(w.get("door", 0)) != Model.DOOR_NONE and absf(float(w["points"][0][0]) - x) < 0.5 and absf(float(w["points"][0][1]) - (mid - 60)) < 0.5:
			return str(w["id"])
	return ""


func make_view(doc: Dictionary) -> MapView:
	var view := MapView.new()
	view.size = Vector2(1200, 800)
	add_child(view)
	view.set_map(doc)
	await _frames(6)
	view.flush_updates()
	return view


## The visibility a fresh MapVision computes for the same walls and sources.
func full(view: MapView) -> MapVision:
	var v := MapVision.new()
	v.set_ground(view.vision.ground)
	v.set_walls(view.wall_segments("sight"), view.wall_segments("light"))
	v.compute(view.call("_vision_sources"), [], view.get_map_rect(), false, view.get_cell_px())
	return v


func same_as_full(view: MapView, what: String) -> void:
	var ref := full(view)
	var diff := 0
	for gy in 40:
		for gx in 40:
			var p := Vector2((gx + 0.5) * W / 40.0, (gy + 0.5) * H / 40.0)
			if ref.is_visible(p) != view.vision.is_visible(p):
				diff += 1
	check(diff == 0, "%s: same as a full recomputation (%d of 1600 points differ)" % [what, diff])


func segs_key(list: Array) -> PackedStringArray:
	var out := PackedStringArray()
	for s: Dictionary in list:
		out.append("%s|%d|%.1f,%.1f|%.1f,%.1f" % [s["wall"], s["index"], s["a"].x, s["a"].y, s["b"].x, s["b"].y])
	out.sort()
	return out


func toggle_ms(view: MapView, id: String, state: int) -> float:
	var t0 := Time.get_ticks_usec()
	view.set_door_state(id, state)
	view.flush_updates()
	return (Time.get_ticks_usec() - t0) / 1000.0


func _case(grid_type: String, _bg: bool) -> void:
	var doc := build_doc(grid_type)
	var view := await make_view(doc)
	var segs := view.wall_segments("sight").size()
	check(segs >= 2500, "[%s] a wall-heavy map (%d sight segments)" % [grid_type, segs])
	# the door at c = 2 joins room (1,1) with PC 0 and room (2,1) with the ogre: it reaches PC 0's sight only
	var id := door_id(doc, 2, 1)
	check(not id.is_empty(), "[%s] the door exists" % grid_type)
	var before := view.vision.computed_total
	view.set_door_state(id, Model.DOOR_OPEN)
	view.flush_updates()
	await _settle(view)
	var n := view.vision.computed_total - before
	check(n >= 1 and n <= 2, "[%s] opening recomputes only the sources it reaches (%d of 6)" % [grid_type, n])
	same_as_full(view, "[%s] open" % grid_type)
	for ch: String in ["sight", "light", "move"]:
		check(segs_key(view.wall_segments(ch)) == segs_key(MapGeo.wall_segments(doc["walls"], ch, view.get_cell_px())), "[%s] %s segments equal a full rebuild" % [grid_type, ch])
	view.set_door_state(id, Model.DOOR_CLOSED)
	view.flush_updates()
	await _settle(view)
	same_as_full(view, "[%s] closed" % grid_type)
	view.set_door_state(id, Model.DOOR_LOCKED)
	view.flush_updates()
	await _settle(view)
	same_as_full(view, "[%s] locked" % grid_type)
	view.set_door_state(id, Model.DOOR_CLOSED)
	view.flush_updates()
	await _settle(view)
	if grid_type == "square":
		var times: Array = []
		for i in 5:
			times.append(toggle_ms(view, id, Model.DOOR_OPEN if i % 2 == 0 else Model.DOOR_CLOSED))
			await _settle(view)
		times.sort()
		var med: float = times[2]
		print("door toggle main thread median %.1f ms (%s)" % [med, str(times)])
		check(med <= 25.0, "a door costs the main thread ≤ 25 ms (median %.1f ms, goal 16)" % med)
	view.queue_free()
	await _frames(2)


## Wait until a background result (task 4) has arrived; without one this is one frame.
func _settle(view: MapView) -> void:
	for i in 30:
		await get_tree().process_frame
		if not view.vision.has_method("busy") or not bool(view.vision.call("busy")):
			break
	view.flush_updates()


## Task 4: opening in the background, closing dark at once – on a door that all six sources see.
func _task4() -> void:
	var doc := build_doc("square", true)
	var view := await make_view(doc)
	var cw := W / COLS
	var rh := H / ROWS
	var id := door_id(doc, 2, 1)
	var behind := Vector2(2.5 * cw, 1.5 * rh)       # middle of the ogre's room, behind the door from PC 0
	var ogre: MapToken = view.get_token_node("ogre")
	# open: the old picture may stay for a moment, then the full result
	check(not view.vision.is_visible(behind), "closed door: the room behind is dark")
	var t0 := Time.get_ticks_usec()
	view.set_door_state(id, Model.DOOR_OPEN)
	view.flush_updates()
	var open_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var frames := 0
	while frames < 5 and not view.vision.is_visible(behind):
		await get_tree().process_frame
		frames += 1
	check(view.vision.is_visible(behind), "open door: the room behind becomes visible within 5 frames (%d)" % frames)
	await _settle(view)
	same_as_full(view, "after opening in the background")
	check(ogre.player_visible, "the ogre is seen through the open door")
	# close: dark in the same call – no frame where anyone sees through the closed door
	t0 = Time.get_ticks_usec()
	view.set_door_state(id, Model.DOOR_CLOSED)
	view.flush_updates()
	var close_ms := (Time.get_ticks_usec() - t0) / 1000.0
	check(not view.vision.is_visible(behind), "closing: the room behind is dark at once")
	check(not ogre.player_visible, "closing: the ogre behind the door is hidden at once")
	var leak := 0
	for gy in 10:
		for gx in 10:
			var p := Vector2(2.0 * cw + (gx + 0.5) * cw / 10.0, 1.0 * rh + (gy + 0.5) * rh / 10.0)
			if view.vision.is_visible(p):
				leak += 1
	check(leak == 0, "closing: no point of the room behind is visible (%d)" % leak)
	await _settle(view)
	same_as_full(view, "after closing, refined in the background")
	check(open_ms <= 25.0 and close_ms <= 25.0, "door on the main thread ≤ 25 ms (open %.1f, close %.1f; goal 16)" % [open_ms, close_ms])
	# open / close / open without a frame in between: the newest state wins
	view.set_door_state(id, Model.DOOR_OPEN)
	view.flush_updates()
	view.set_door_state(id, Model.DOOR_CLOSED)
	view.flush_updates()
	view.set_door_state(id, Model.DOOR_OPEN)
	view.flush_updates()
	await _settle(view)
	await _frames(5)
	view.flush_updates()
	same_as_full(view, "open / close / open quickly")
	check(view.vision.is_visible(behind), "after quick clicking the door is open and the room visible")
	# GM map and player view show the same fog: the fog holds the merged background result
	var fog_polys: Array = view.fog.get("_vis_polys")
	check(fog_polys == view.vision.polygons(), "GM fog shows the merged vision (%d / %d polygons)" % [fog_polys.size(), view.vision.polygons().size()])
	# ending while a background calculation runs: no crash, the result is dropped
	view.set_door_state(id, Model.DOOR_CLOSED)
	view.flush_updates()
	view.set_door_state(id, Model.DOOR_OPEN)
	view.flush_updates()
	view.queue_free()
	await _frames(10)
	check(true, "a map closed during a background calculation does not crash")


## review C1: a door opens (its result is computed in the background) and, before that result is taken over, a second
## door further on closes. The old result must not be taken over: nobody sees through the closed second door.
func _two_doors() -> void:
	var doc := build_doc("square")
	var view := await make_view(doc)
	var cw := W / COLS
	var rh := H / ROWS
	var d1 := door_id(doc, 2, 1)          # PC 0's room (1,1) -> the ogre's room (2,1)
	var d2 := door_id(doc, 3, 1)          # the ogre's room (2,1) -> room (3,1)
	view.set_door_state(d2, Model.DOOR_OPEN)
	view.flush_updates()
	await _settle(view)
	view.set_door_state(d1, Model.DOOR_OPEN)
	view.flush_updates()                  # PC 0 is recomputed in the background with d2 still open
	view.set_door_state(d2, Model.DOOR_CLOSED)
	view.flush_updates()                  # d2 closes before that result is taken over
	await _settle(view)
	await _frames(3)
	view.flush_updates()
	var far := Vector2(3.5 * cw, 1.5 * rh)  # middle of room (3,1), behind the closed d2
	check(not view.vision.is_visible(far), "two doors: nobody sees through the second, closed door")
	check(view.vision.is_visible(Vector2(2.5 * cw, 1.5 * rh)), "two doors: the room behind the open first door is visible")
	same_as_full(view, "two doors, the second closed before the first result arrived")
	view.queue_free()
	await _frames(2)


## The visibility a fresh MapVision computes with the view's lights and darkness.
func full_lit(view: MapView) -> MapVision:
	var v := MapVision.new()
	v.set_ground(view.vision.ground)
	v.set_walls(view.wall_segments("sight"), view.wall_segments("light"))
	v.compute(view.call("_vision_sources"), view.call("_vision_lights"), view.get_map_rect(), true, view.get_cell_px())
	return v


## Rooms (0..3, 1) densely: lit patches are small.
func same_as_lit(view: MapView, what: String) -> void:
	var ref := full_lit(view)
	var cw := W / COLS
	var rh := H / ROWS
	var diff := 0
	for gy in 30:
		for gx in 120:
			var p := Vector2((gx + 0.5) * 4.0 * cw / 120.0, rh + (gy + 0.5) * rh / 30.0)
			if ref.is_visible(p) != view.vision.is_visible(p):
				diff += 1
	check(diff == 0, "%s: same as a full recomputation with lights (%d of 3600 points differ)" % [what, diff])


## review C2: in darkness a source sees only its own small circle and lit patches. Opening a door to a lit room (a light
## far from the door: "far") or a light shining through the opened door into the source's room ("spill") changes what
## the source sees even though its visible area does not touch the door.
func _dark(where: String) -> void:
	var doc := build_doc("square")
	doc["environment"]["darkness"] = 1.0
	doc["environment"]["global_light"] = false
	var cw := W / COLS
	var rh := H / ROWS
	var lt := Model.light()
	lt["bright"] = 1.0
	lt["dim"] = 1.5
	lt["pos"] = [2.8 * cw, 1.5 * rh] if where == "far" else [2.15 * cw, 1.5 * rh]
	doc["lights"] = [lt]
	var view := await make_view(doc)
	check(bool(view.get("_limited")), "[dark %s] darkness applies" % where)
	same_as_lit(view, "[dark %s] closed" % where)
	var id := door_id(doc, 2, 1)
	view.set_door_state(id, Model.DOOR_OPEN)
	view.flush_updates()
	await _settle(view)
	await _frames(3)
	view.flush_updates()
	same_as_lit(view, "[dark %s] open" % where)
	view.set_door_state(id, Model.DOOR_CLOSED)
	view.flush_updates()
	await _settle(view)
	await _frames(3)
	view.flush_updates()
	same_as_lit(view, "[dark %s] closed again" % where)
	view.queue_free()
	await _frames(2)
