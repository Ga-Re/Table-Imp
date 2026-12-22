extends Node
## The fast paths of the map view show the same as the slow ones: many items at once, moved items, cached lines of
## sight in darkness, particles and redraw keys, resting viewport, fog files that need no new save.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/map_speed_test.gd

var failures := 0
var rng := RandomNumberGenerator.new()


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		print("TEST FAIL: " + what)


func run() -> void:
	rng.seed = 11
	var fire := Model.composite("fire")
	fire["components"] = [{"id": "p", "type": "particles", "pos": [0, 0], "particles": {"preset": "fire"}}]
	MapAssets.register_composite("speed-fire", fire)
	var torch := Model.composite("torch")
	torch["components"] = [{"id": "l", "type": "light", "pos": [0.5, 0], "light": {"bright": 2.0, "dim": 4.0, "anim": {"type": "torch"}}}]
	MapAssets.register_composite("speed-torch", torch)
	await _order()
	await _moves()
	await _sight()
	await _door_dark()
	await _particles()
	await _keys()
	await _rest()
	await _fog_files()
	await _npc_drag()
	MapAssets.unregister("speed-fire")
	MapAssets.unregister("speed-torch")
	print("map_speed_test: %d failure(s)" % failures)


func _view(doc: Dictionary) -> MapView:
	var v := MapView.new()
	v.size = Vector2(1200, 800)
	add_child(v)
	v.set_map(doc)
	await _frames(4)
	v.flush_updates()
	return v


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _obj(id: String, z: int, asset: String = "") -> Dictionary:
	var o := Model.map_object()
	o["id"] = id
	o["asset_id"] = asset
	o["z"] = z
	o["pos"] = [rng.randf_range(100, 2900), rng.randf_range(100, 1900)]
	if rng.randf() < 0.2:
		o["frame"] = "attachment"
	return o


## Drawing order of all objects as the old code made it: by z, equal z in the order the nodes came.
func _ids(v: MapView) -> Array:
	var out: Array = []
	for lid: String in v.get("_layer_order"):
		out.append(((v.get("_layers")[lid]["obj"] as Node).get_children()).map(func(n: MapObject) -> String: return str(n.data["id"])))
	for f: String in MapLayers.OBJECT_FRAMES:
		out.append(v.frame_node(f).get_children().map(func(n: MapObject) -> String: return str(n.data["id"])))
	return out


func _expected(list: Array) -> Array:
	var order: Array = range(list.size())
	order.sort_custom(func(a: int, b: int) -> bool:
		var za := int(list[a]["z"])
		var zb := int(list[b]["z"])
		return za < zb if za != zb else a < b)
	return order.map(func(i: int) -> String: return str(list[i]["id"]))


func _order() -> void:
	var a := Model.map("A", 3000, 2000)
	for i in 60:
		a["objects"].append(_obj("o%d" % i, rng.randi_range(-3, 3)))
	var b := a.duplicate(true)
	var va := await _view(a)
	var vb := await _view(b)
	check(_ids(va) == _ids(vb), "two equal maps start in the same order")
	for round in 12:
		var fresh: Array = []
		for i in 7:
			fresh.append(_obj("n%d_%d" % [round, i], rng.randi_range(-3, 3)))
		var copy := fresh.duplicate(true)
		a["objects"].append_array(fresh)
		va.add_items("object", fresh)
		for d: Dictionary in copy:
			b["objects"].append(d)
			vb.add_item("object", str(d["id"]))
		check(_ids(va) == _ids(vb), "round %d: added at once = added one by one" % round)
		# z changes: single ones and the bottom one to the very top
		for i in 4:
			var k := rng.randi_range(0, (a["objects"] as Array).size() - 1)
			var z := 50 + round if i == 0 else rng.randi_range(-3, 3)
			a["objects"][k]["z"] = z
			b["objects"][k]["z"] = z
			va.update_item("object", str(a["objects"][k]["id"]))
			vb.update_items("object", [b["objects"][k]["id"]])
		check(_ids(va) == _ids(vb), "round %d: same after z changes" % round)
		for ids: Array in _ids(va):
			var last := -999999
			for id: String in ids:
				var z2 := int(va.find_item("object", id)["z"])
				check(z2 >= last, "round %d: sorted by z" % round)
				last = z2
	# all new, equal z: insertion order; checked against a plain stable sort
	var c := Model.map("C", 3000, 2000)
	var vc := await _view(c)
	var many: Array = []
	for i in 80:
		var o := _obj("m%d" % i, rng.randi_range(0, 4))
		o.erase("frame")
		many.append(o)
	c["objects"].append_array(many)
	vc.add_items("object", many)
	var flat: Array = []
	for ids: Array in _ids(vc):
		flat.append_array(ids)
	check(flat == _expected(many), "added at once: by z, equal z in the order given")
	# removing, and ids that are gone
	c["objects"].remove_at(3)
	vc.update_items("object", ["m0", "m1", "m2", "m3", "m4"])
	check(vc.get_item_node("object", "m3") == null and vc.get_item_node("object", "m4") != null, "update_items removes what is gone")
	for v: MapView in [va, vb, vc]:
		v.queue_free()
	await _frames(2)


func _moves() -> void:
	var a := Model.map("M", 3000, 2000)
	for i in 12:
		a["objects"].append(_obj("o%d" % i, i % 3, "speed-torch" if i % 4 == 0 else ""))
	a["objects"][2]["label"] = "Chest"
	var tok := Model.token("Hero")
	tok["id"] = "hero"
	tok["kind"] = "pc"
	tok["pos"] = [500, 500]
	a["tokens"] = [tok]
	# o1 rides on o0, o5 on o1 (moved with its parent and by itself)
	MapAttach.attach(a["objects"], a["objects"][1], a["objects"][0])
	MapAttach.attach(a["objects"], a["objects"][5], a["objects"][1])
	var b := a.duplicate(true)
	var va := await _view(a)
	var vb := await _view(b)
	for round in 6:
		var ids: Array = [["o0", "o3", "o4"], ["o1", "o2"], ["o5", "o0"], ["o0"], ["o8", "o2", "o1"], ["o7"]][round]
		for doc: Dictionary in [a, b]:
			for d: Dictionary in doc["objects"]:
				if ids.has(str(d["id"])):
					d["pos"] = [float(d["pos"][0]) + 31.0, float(d["pos"][1]) - 12.0]
					d["rotation"] = 15.0 * round
					d["scale"] = 1.0 + 0.1 * round
		va.move_items("object", ids.map(func(id: String) -> Dictionary: return va.find_item("object", id)))
		for id: String in ids:
			vb.update_item("object", id)
		va.flush_updates()
		vb.flush_updates()
		for d: Dictionary in a["objects"]:
			var id := str(d["id"])
			check(va.get_item_node("object", id).transform.is_equal_approx(vb.get_item_node("object", id).transform), "round %d: %s stands where update_item puts it" % [round, id])
		check(str(a["objects"]) == str(b["objects"]), "round %d: same data (attachments)" % round)
		check(_ids(va) == _ids(vb), "round %d: order untouched" % round)
	var la: Array = (va.call("_vision_lights") as Array).map(func(l: Dictionary) -> Vector2: return (l["pos"] as Vector2).round())
	var lb: Array = (vb.call("_vision_lights") as Array).map(func(l: Dictionary) -> Vector2: return (l["pos"] as Vector2).round())
	check(la == lb and not la.is_empty(), "the lights went along")
	tok["pos"] = [900, 700]
	va.move_items("token", [tok])
	check(va.get_token_node("hero").position == Vector2(900, 700), "a token moves too")
	va.queue_free()
	vb.queue_free()
	await _frames(2)


# ---------------------------------------------------------------- sight in darkness

func _dark_doc() -> Dictionary:
	var doc := Model.map("Dark", 3000, 2000)
	doc["environment"]["darkness"] = 0.9
	doc["environment"]["global_light"] = false
	doc["fog"]["enabled"] = true
	doc["fog"]["mode"] = "vision"
	for i in 40:
		var w := Model.wall("solid")
		w["id"] = "w%d" % i
		var p := Vector2(rng.randf_range(0, 3000), rng.randf_range(0, 2000))
		w["points"] = [[p.x, p.y], [p.x + rng.randf_range(-300, 300), p.y + rng.randf_range(-300, 300)]]
		if i % 5 == 0:
			w["door"] = Model.DOOR_NONE + 1
			w["door_state"] = Model.DOOR_CLOSED
		doc["walls"].append(w)
	for i in 4:
		var t := Model.token("PC %d" % i)
		t["id"] = "pc%d" % i
		t["kind"] = "pc"
		t["pos"] = [400 + i * 700, 1000]
		t["vision"] = {"enabled": true, "range": 12.0 if i == 1 else 0.0, "darkvision": 3.0 if i == 2 else 0.0}
		t["light"] = {"bright": 3.0, "dim": 6.0, "enabled": true} if i % 2 == 0 else {}
		doc["tokens"].append(t)
	var l := Model.light()
	l["id"] = "lamp"
	l["pos"] = [1500, 600]
	doc["lights"] = [l]
	return doc


## The same sources, lights and walls worked out from nothing.
func _same_as_full(v: MapView, what: String) -> void:
	var ref := MapVision.new()
	ref.set_ground(v.vision.ground)
	ref.set_walls(v.wall_segments("sight"), v.wall_segments("light"))
	ref.compute(v.call("_vision_sources"), v.call("_vision_lights"), v.get_map_rect(), true, v.get_cell_px())
	var diff := 0
	for y in 40:
		for x in 60:
			var p := Vector2(x * 50 + 25.3, y * 50 + 25.7)
			if ref.is_visible(p) != v.vision.is_visible(p):
				diff += 1
	check(diff == 0, "%s: like worked out from nothing (%d points differ)" % [what, diff])


func _settle(v: MapView) -> void:
	for i in 40:
		await get_tree().process_frame
		if not v.vision.busy():
			break
	await _frames(2)
	v.flush_updates()


func _sight() -> void:
	for grid: String in ["square", "iso"]:
		var doc := _dark_doc()
		doc["grid"]["type"] = grid
		var v := await _view(doc)
		v.drag_look_interval = 0.0
		_same_as_full(v, grid + " start")
		# one torch bearer moves: one new line of sight, all pictures right
		v.begin_token_drag("pc0")
		v.drag_token("pc0", Vector2(460, 1010), false)
		var before := v.vision.los_total
		v.flush_updates()
		check(v.vision.los_total - before == 1, "%s: a dragged torch costs one line of sight (%d)" % [grid, v.vision.los_total - before])
		_same_as_full(v, grid + " torch dragged")
		v.end_token_drag("pc0")
		v.flush_updates()
		_same_as_full(v, grid + " torch dropped")
		for i in 14:
			match i % 7:
				0, 1:
					v.set_door_state("w%d" % ((i % 8) * 5), Model.DOOR_OPEN if i < 7 else Model.DOOR_CLOSED)
				2:
					v.move_token("pc%d" % (i % 4), Vector2(rng.randf_range(100, 2900), rng.randf_range(100, 1900)))
				3:
					var w := v.find_item("wall", "w%d" % (i + 3))
					w["points"][1] = [rng.randf_range(0, 3000), rng.randf_range(0, 2000)]
					v.update_item("wall", str(w["id"]))
				4:
					v.find_item("light", "lamp")["pos"] = [rng.randf_range(100, 2900), rng.randf_range(100, 1900)]
					v.update_item("light", "lamp")
				5:
					# a door moves together with a torch, before the background result is there
					v.set_door_state("w5", Model.DOOR_CLOSED if i < 7 else Model.DOOR_OPEN)
					v.flush_updates()
					v.move_token("pc2", Vector2(rng.randf_range(100, 2900), rng.randf_range(100, 1900)))
				6:
					v.find_item("token", "pc1")["vision"]["range"] = 5.0 + i
					v.update_token("pc1")
			v.flush_updates()
			await _settle(v)
			_same_as_full(v, "%s step %d" % [grid, i])
		v.queue_free()
		await _frames(2)


## A door between a torch bearer and a lit room: the kept line of sight must not outlive a change of the door or a wall.
func _door_dark() -> void:
	var doc := _dark_doc()
	doc["tokens"] = [doc["tokens"][0]]
	doc["tokens"][0]["pos"] = [1000, 1000]
	doc["lights"][0]["pos"] = [1900, 1000]
	var d := Model.wall("solid")
	d["id"] = "door"
	d["points"] = [[1500, 0], [1500, 2000]]
	d["door"] = Model.DOOR_NONE + 1
	d["door_state"] = Model.DOOR_CLOSED
	doc["walls"] = [d]
	var v := await _view(doc)
	var behind := Vector2(1900, 1050)
	for state: int in [Model.DOOR_OPEN, Model.DOOR_CLOSED, Model.DOOR_OPEN]:
		v.set_door_state("door", state)
		v.flush_updates()
		if state == Model.DOOR_CLOSED:
			check(not v.vision.is_visible(behind), "dark: nobody sees through the closed door, not for one frame")
		await _settle(v)
		check(v.vision.is_visible(behind) == (state == Model.DOOR_OPEN), "dark: the lit room behind the door is seen only while it is open")
		_same_as_full(v, "dark door %d" % state)
		# the lamp moves: only the lit parts are new
		var n := v.vision.los_total
		v.find_item("light", "lamp")["pos"] = [1900 + state, 1010]
		v.update_item("light", "lamp")
		v.flush_updates()
		check(v.vision.los_total == n, "dark: a moved lamp costs no line of sight")
		_same_as_full(v, "dark door %d, lamp moved" % state)
	# the lamp moves before the background result of the door is there: worked out at once, with the new walls
	for state2: int in [Model.DOOR_CLOSED, Model.DOOR_OPEN]:
		v.set_door_state("door", state2)
		v.flush_updates()
		v.find_item("light", "lamp")["pos"] = [1900 + state2, 990]
		v.update_item("light", "lamp")
		v.flush_updates()
		check(v.vision.is_visible(behind) == (state2 == Model.DOOR_OPEN), "dark: door %d and lamp changed together" % state2)
		await _settle(v)
		_same_as_full(v, "dark door %d and lamp" % state2)
	# the same with a door and a moved token before the background is done
	v.set_door_state("door", Model.DOOR_CLOSED)
	v.flush_updates()
	v.move_token("pc0", Vector2(1010, 1000))
	v.flush_updates()
	check(not v.vision.is_visible(behind), "dark: closed and moved at once: the room is dark")
	await _settle(v)
	_same_as_full(v, "dark closed and moved")
	v.find_item("wall", "door")["points"] = [[1500, 0], [1500, 100]]
	v.update_item("wall", "door")
	v.flush_updates()
	check(v.vision.is_visible(behind), "dark: the wall is shortened: the room is seen")
	v.queue_free()
	await _frames(2)


# ---------------------------------------------------------------- redraw

func _key_class(v: MapView) -> Variant:
	return (App.get("_continuous") as Dictionary).get("mapview_%d" % v.get_instance_id())


func _particles() -> void:
	var doc := Model.map("Fire", 8000, 6000)
	var o := _obj("fire", 0, "speed-fire")
	o["pos"] = [7000, 5000]
	doc["objects"] = [o]
	var v := await _view(doc)
	var p: CPUParticles2D = (v.get_item_node("object", "fire") as MapObject).composite.particles[0]
	v.set_view(Vector2(7000, 5000), 1.0)
	v.flush_updates()
	check(p.can_process() and _key_class(v) == true, "fire in the picture: it burns, at the reduced rate")
	v.set_view(Vector2(600, 400), 1.0)
	v.flush_updates()
	check(not p.can_process() and _key_class(v) == null, "fire outside the picture: rests, nothing redraws")
	v.set_view(Vector2(7000 + 640, 5000), 1.0)
	v.flush_updates()
	check(p.can_process(), "just outside the edge its flames may still show: it burns")
	v.hide()
	v.flush_updates()
	check(not p.can_process(), "view hidden: the particles rest")
	var win := SubViewport.new()
	win.size = Vector2i(800, 600)
	add_child(win)
	var cam := v.attach_player_viewport(win)
	cam.set_view(Vector2(7000, 5000), 1.0)
	v.flush_updates()
	check(p.can_process() and _key_class(v) == true, "hidden, but on the player display: it burns")
	v.detach_player_viewport(win)
	win.queue_free()
	v.flush_updates()
	check(not p.can_process(), "player display closed: rests")
	v.show()
	v.flush_updates()
	check(p.can_process(), "shown again: burns")
	v.set_animations_enabled(false)
	v.flush_updates()
	v.set_view(Vector2(7000, 5000), 1.0)
	v.flush_updates()
	check(not p.can_process(), "animations off wins over being in the picture")
	v.queue_free()
	await _frames(2)


func _keys() -> void:
	var doc := Model.map("Keys", 3000, 2000)
	doc["objects"] = [_obj("t", 0, "speed-torch")]
	doc["objects"][0].erase("frame")
	doc["objects"][0]["pos"] = [600, 400]
	var v := await _view(doc)
	check(_key_class(v) == true, "flicker asks for redraws as decoration")
	v.center_on(Vector2(700, 500), true)
	check((App.get("_continuous") as Dictionary).get("mapview_%d_cam" % v.get_instance_id()) == false, "a camera glide asks for the full rate")
	# only an animated token: its clock runs, but nothing is redrawn without need
	doc["objects"].clear()
	v.remove_item("object", "t")
	var fr := AnimFrames.new()
	var frames: Array[Texture2D] = []
	for i in 3:
		var im := Image.create(16, 16, false, Image.FORMAT_RGBA8)
		im.fill([Color.RED, Color.GREEN, Color.BLUE][i])
		frames.append(ImageTexture.create_from_image(im))
	fr.setup(frames, PackedFloat32Array([0.05, 0.05, 0.05]))
	MapAssets.register_anim("speed-anim", fr)
	var t := Model.token("A")
	t["asset_id"] = "speed-anim"
	t["pos"] = [600, 400]
	v.add_token(t)
	v.set_view(Vector2(600, 400), 1.0)
	await _frames(3)
	v.flush_updates()
	if v.get_token_node(str(t["id"])).is_animated():
		check(_key_class(v) == null and v.is_processing(), "an animated token alone: its clock runs without continuous redraw")
		v.set_view(Vector2(2600, 1700), 2.0)
		v.flush_updates()
		await _frames(2)
		check(not v.is_processing(), "outside the picture: clock off")
	else:
		check(false, "the token is animated")
	MapAssets.unregister("speed-anim")
	v.queue_free()
	await _frames(2)


func _rest() -> void:
	var v := await _view(Model.map("Rest", 3000, 2000))
	v.set_view(Vector2(900, 700), 1.5)
	var full := v.get_map_viewport().size
	var rect := v.get_view_rect()
	v.call("_rest_viewport")
	check(v.get_map_viewport().size == full, "a shown view keeps its size")
	v.hide()
	check(not (v.get("_rest_timer") as Timer).is_stopped(), "hidden: the clock runs")
	v.call("_rest_viewport")
	check(v.get_map_viewport().size == MapView.REST_SIZE, "hidden for long: small")
	check(v.get_view_rect().is_equal_approx(rect), "…but it still tells what it shows (%s)" % v.get_view_rect())
	v.size = Vector2(1000, 700)
	await _frames(1)
	check(v.get_map_viewport().size == MapView.REST_SIZE, "resized while resting: stays small")
	v.size = Vector2(1200, 800)
	v.show()
	check(v.get_map_viewport().size == full and v.get_view_rect().is_equal_approx(rect), "shown: size and view are back at once")
	check(v.get_map_viewport().render_target_update_mode == SubViewport.UPDATE_ALWAYS, "the first frame draws the map")
	await _frames(4)
	check(v.get_map_viewport().render_target_update_mode == SubViewport.UPDATE_WHEN_VISIBLE, "then only while visible")
	v.queue_free()
	await _frames(2)


# ---------------------------------------------------------------- fog files (the mask itself needs a window)

func _fog_files() -> void:
	var doc := Model.map("Fog", 3000, 2000)
	doc["fog"]["enabled"] = true
	var v := await _view(doc)
	await _frames(4)
	var s := v.fog.saved_state()
	check(s != 0, "nothing waiting: the fog has a state")
	var file := "user://speed_fog.png"
	var f := FileAccess.open(file, FileAccess.WRITE)
	f.store_string("x")
	f.close()
	v.call("_on_fog_written", true, {file: s}, Callable())
	check(v.call("_fog_file_current", file, v.fog.saved_state()), "just written: the file is current")
	v.fog_reveal_rect(Rect2(100, 100, 300, 300))
	check(v.fog.saved_state() == 0, "a stamp is waiting: no state to save as final")
	await _frames(4)
	check(v.fog.saved_state() != 0 and not v.call("_fog_file_current", file, v.fog.saved_state()), "revealed: the file is old")
	v.call("_on_fog_written", true, {file: v.fog.saved_state()}, Callable())
	var snap := v.fog.snapshot()
	check(int(snap["state"]) == v.fog.saved_state() and v.call("_fog_file_current", file, int(snap["state"])), "a kept level knows its state")
	v.fog_reset()
	await _frames(4)
	check(not v.call("_fog_file_current", file, v.fog.saved_state()), "reset: the file is old")
	v.fog.restore(snap)
	await _frames(4)
	check(not v.call("_fog_file_current", file, v.fog.saved_state()), "restored: written once more")
	var now := v.fog.saved_state()
	v.call("_on_fog_written", false, {file: now}, Callable())
	check(not v.call("_fog_file_current", file, now), "a failed save counts as not saved")
	v.call("_on_fog_written", true, {file: now}, Callable())
	DirAccess.remove_absolute(ProjectSettings.globalize_path(file))
	check(not v.call("_fog_file_current", file, now), "the file is gone: saved again")
	var st := v.fog.state
	v.set_map(Model.map("Other", 3000, 2000))
	check(v.fog.state != st, "another map: another state")
	v.queue_free()
	await _frames(2)


func _npc_drag() -> void:
	var doc := Model.map("Snd", 3000, 2000)
	var snd := Model.sound()
	snd["pos"] = [500, 500]
	doc["sounds"] = [snd]
	for k: String in ["pc", "enemy"]:
		var t := Model.token(k)
		t["id"] = k
		t["kind"] = k
		t["pos"] = [600, 600]
		doc["tokens"].append(t)
	var v := await _view(doc)
	v.drag_look_interval = 0.0
	v.begin_token_drag("enemy")
	v.drag_token("enemy", Vector2(700, 700), false)
	check(int(v.get("_dirty")) & MapView.D_SOUND == 0, "dragging someone who hears nothing leaves the sounds alone")
	v.end_token_drag("enemy", false)
	v.flush_updates()
	v.begin_token_drag("pc")
	v.drag_token("pc", Vector2(700, 700), false)
	check(int(v.get("_dirty")) & MapView.D_SOUND != 0, "dragging a listener updates them")
	v.end_token_drag("pc", false)
	v.flush_updates()
	v.queue_free()
	await _frames(2)
