extends Node
## Sound blockers of placed composites in the map runtime (follow-up "sound blocker"):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/soundblocker_test.gd
## A fireplace placed on a map muffles its fire (and every other map sound) for a listener behind
## its masonry; the blocker follows the object's position / rotation / scale / flip, disappears
## when the object is hidden or removed, follows asset edits (reload_asset), blocks only sound,
## and survives a JSON save / load of the map and the asset.

const CELL := 100.0
const AID := "sb-test-fireplace"

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s (got %s, expected %s)" % [msg, str(a), str(b)])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	await _test_placed_fireplace()
	await _test_round_trip()
	await _test_bench()
	MapAssets.unregister(AID)


func _fireplace() -> Dictionary:
	return AssetDoc.build_template("fireplace", func(_id: String) -> bool: return false)


func _make_view(map: Dictionary) -> MapView:
	var view := MapView.new()
	view.size = Vector2(400, 300)
	add_child(view)
	view.set_map(map)
	return view


## Gain of the object's composite sound for a listener at `listener` (map px), computed with the
## view's live sound segments exactly as MapView._apply_sounds does.
func _gain(view: MapView, obj_id: String, listener: Vector2) -> Dictionary:
	var o := view.get_item_node("object", obj_id) as MapObject
	if o == null or o.composite == null or o.composite.sounds.is_empty():
		return {"gain": -1.0, "muffled": false}
	var s: MapSound = o.composite.sounds[0]
	return MapSound.gain_for(s.data, s.global_position, s.get_radius_px(), PackedVector2Array([listener]), view.wall_segments("sound"))


func _test_placed_fireplace() -> void:
	MapAssets.register_composite(AID, _fireplace())
	var map := Model.map("Sound blockers", 3000, 3000)
	var obj := Model.map_object(AID)
	obj["id"] = "fp"
	obj["pos"] = [1500.0, 1500.0]
	map["objects"] = [obj]
	var view := _make_view(map)
	await frames()
	var c := Vector2(1500, 1500)
	check(MapView.SUPPORTS_SOUND_BLOCKERS and AssetDoc.map_supports_sound_blockers(), "engine announces sound blocker support")
	var walls := view.object_sound_walls()
	eq(walls.size(), 1, "placed fireplace contributes one sound wall")
	if walls.is_empty():
		view.queue_free()
		return
	eq(str(walls[0]["id"]), "obj:fp:" + str(_blocker_id(_fireplace_doc(view))), "wall id names object + component")
	eq(int(walls[0]["sight"]), Model.SENSE_NONE, "blocks no sight")
	eq(int(walls[0]["light"]), Model.SENSE_NONE, "blocks no light")
	eq(int(walls[0]["move"]), Model.SENSE_NONE, "blocks no movement")
	check(view.derived_walls().is_empty(), "not exported as a derived wall")
	check(view.has_line_of_sight(c + Vector2(0, -50), c + Vector2(0, -300)), "line of sight through the masonry stays open")
	eq(view.wall_segments("sound").size(), 3, "three sound segments (open U)")

	var front := _gain(view, "fp", c + Vector2(0, 200))
	var behind := _gain(view, "fp", c + Vector2(0, -200))
	var side := _gain(view, "fp", c + Vector2(200, 0))
	check(float(front["gain"]) > 0.0 and not bool(front["muffled"]), "in front of the fireplace: clear (%.2f)" % float(front["gain"]))
	check(bool(behind["muffled"]), "behind the fireplace: muffled")
	check(float(behind["gain"]) < float(front["gain"]) * 0.5, "behind is much quieter (%.2f vs %.2f)" % [float(behind["gain"]), float(front["gain"])])
	check(bool(side["muffled"]), "beside the fireplace: muffled by the side wall")

	# another map sound behind the fireplace is muffled for a listener in front too
	var snd := Model.sound()
	snd["id"] = "brook"
	snd["pos"] = [1500.0, 1100.0]
	snd["radius"] = 10.0
	map["sounds"] = [snd]
	view.add_item("sound", "brook")
	var r := MapSound.gain_for(snd, Vector2(1500, 1100), 10.0 * CELL, PackedVector2Array([c + Vector2(0, 200)]), view.wall_segments("sound"))
	check(bool(r["muffled"]), "a map sound behind the masonry is muffled too")

	# rotation 180°: front and back swap
	obj["rotation"] = 180.0
	view.update_item("object", "fp")
	front = _gain(view, "fp", c + Vector2(0, 200))
	behind = _gain(view, "fp", c + Vector2(0, -200))
	check(bool(front["muffled"]) and not bool(behind["muffled"]), "rotated 180°: the back is now below")
	# rotation 90° (clockwise on screen): the back faces +x
	obj["rotation"] = 90.0
	view.update_item("object", "fp")
	check(bool(_gain(view, "fp", c + Vector2(200, 0))["muffled"]), "rotated 90°: muffled on the +x side")
	check(not bool(_gain(view, "fp", c + Vector2(-200, 0))["muffled"]), "rotated 90°: clear on the -x side")
	# flip_v mirrors the U as well
	obj["rotation"] = 0.0
	obj["flip_v"] = true
	view.update_item("object", "fp")
	check(bool(_gain(view, "fp", c + Vector2(0, 200))["muffled"]) and not bool(_gain(view, "fp", c + Vector2(0, -200))["muffled"]), "flip_v: the back is below")
	obj["flip_v"] = false
	# scale 3: a listener 1.2 cells behind is now INSIDE the U (clear), 2 cells to the side still outside
	obj["scale"] = 3.0
	view.update_item("object", "fp")
	var pts := Store.points(view.object_sound_walls()[0]["points"])
	check(absf(pts[0].x - (1500.0 - 0.95 * 3.0 * CELL)) < 0.5, "instance scale applies (%.1f)" % pts[0].x)
	check(not bool(_gain(view, "fp", c + Vector2(0, -120))["muffled"]), "scaled: inside the hearth is clear")
	obj["scale"] = 1.0

	# moving the object moves the blocker
	obj["pos"] = [500.0, 500.0]
	view.update_item("object", "fp")
	var moved := Store.points(view.object_sound_walls()[0]["points"])
	check(absf(moved[0].x - (500.0 - 95.0)) < 0.5 and absf(moved[0].y - (500.0 + 40.0)) < 0.5, "blocker follows the object (%s)" % str(moved[0]))
	check(not bool(MapSound.gain_for(snd, Vector2(1500, 1100), 10.0 * CELL, PackedVector2Array([c + Vector2(0, 200)]), view.wall_segments("sound"))["muffled"]), "old place no longer muffles the brook")
	obj["pos"] = [1500.0, 1500.0]
	view.update_item("object", "fp")

	# hiding the object from the players (action menu) removes the blocker, showing restores it
	check(view.run_action("object", "fp", "hide"), "hide action")
	eq(view.object_sound_walls().size(), 0, "hidden object: no blocker")
	check(not bool(_gain(view, "fp", c + Vector2(0, -200))["muffled"]), "hidden object: nothing muffled")
	check(view.run_action("object", "fp", "show"), "show action")
	eq(view.object_sound_walls().size(), 1, "shown again: blocker back")

	# extinguishing the fire does not remove the masonry
	for a in view.get_actions("object", "fp"):
		if str(a["id"]).begins_with("switch_off:"):
			view.run_action("object", "fp", str(a["id"]))
	eq(view.object_sound_walls().size(), 1, "switch off keeps the blocker (never switched)")

	# editing the asset (asset editor save -> Library.item_changed -> reload_asset)
	var edited := _fireplace()
	for comp: Dictionary in edited["components"]:
		if comp["type"] == "sound_blocker":
			comp["visible"] = false
	MapAssets.register_composite(AID, edited)
	eq(view.reload_asset(AID), 1, "reload_asset rebuilt the fireplace")
	eq(view.object_sound_walls().size(), 0, "hidden blocker component after an asset edit: none")
	check(not bool(_gain(view, "fp", c + Vector2(0, -200))["muffled"]), "after the edit: behind is clear")
	MapAssets.register_composite(AID, _fireplace())
	view.reload_asset(AID)
	eq(view.object_sound_walls().size(), 1, "blocker back after the next edit")

	# a GM-only layer: lights and blockers of its objects do not count for the players
	obj["layer"] = "gm"   # Model.map() default layer with gm_only = true
	view.update_layers()
	eq(view.object_sound_walls().size(), 0, "object on a GM-only layer: no blocker")
	obj["layer"] = "objects"
	view.update_layers()
	eq(view.object_sound_walls().size(), 1, "back on a normal layer")

	# removing the object removes the blocker
	map["objects"] = []
	view.remove_item("object", "fp")
	eq(view.object_sound_walls().size(), 0, "removed object: no blocker")
	eq(view.wall_segments("sound").size(), 0, "no sound segments left")

	# a plain wall still blocks sound next to object blockers (doc walls + blockers are merged)
	var w := Model.wall("solid")
	w["id"] = "w1"
	w["points"] = [[100.0, 100.0], [200.0, 100.0]]
	map["walls"] = [w]
	view.update_item("wall", "w1")
	map["objects"] = [obj]
	view.add_item("object", "fp")
	eq(view.wall_segments("sound").size(), 4, "doc wall + blocker segments")
	view.queue_free()
	await frames(1)


func _fireplace_doc(view: MapView) -> Dictionary:
	var o := view.get_item_node("object", "fp") as MapObject
	return o.composite.doc if o != null and o.composite != null else {}


func _blocker_id(doc: Dictionary) -> String:
	for comp: Dictionary in doc.get("components", []):
		if comp["type"] == "sound_blocker":
			return str(comp["id"])
	return ""


## Save / load: the map and the asset go through JSON; the loaded map muffles the same way.
func _test_round_trip() -> void:
	var asset_back: Variant = JSON.parse_string(JSON.stringify(_fireplace()))
	check(asset_back is Dictionary, "asset json parses")
	MapAssets.register_composite(AID, AssetDoc.sanitize(asset_back))
	var map := Model.map("Round trip", 2000, 2000)
	var obj := Model.map_object(AID)
	obj["id"] = "fp"
	obj["pos"] = [1000.0, 1000.0]
	obj["rotation"] = 180.0
	map["objects"] = [obj]
	var map_back: Variant = JSON.parse_string(JSON.stringify(map))
	check(map_back is Dictionary, "map json parses")
	var loaded: Dictionary = Model.fill(map_back, Model.map())
	var view := _make_view(loaded)
	await frames()
	eq(view.object_sound_walls().size(), 1, "loaded map: blocker present")
	var c := Vector2(1000, 1000)
	check(bool(_gain(view, "fp", c + Vector2(0, 200))["muffled"]), "loaded rotated fireplace: below is behind (muffled)")
	check(not bool(_gain(view, "fp", c + Vector2(0, -200))["muffled"]), "loaded rotated fireplace: above is in front (clear)")
	view.queue_free()
	await frames(1)


## Objects without blockers cost nothing; 1,500 placed fireplaces build in a sane time.
func _test_bench() -> void:
	var torch := AssetDoc.build_template("torch", func(_id: String) -> bool: return false)
	MapAssets.register_composite("sb-test-torch", torch)
	var map := Model.map("Bench", 8000, 8000)
	var objs: Array = []
	for i in 1500:
		var o := Model.map_object("sb-test-torch" if i % 2 == 0 else AID)
		o["id"] = "o%d" % i
		o["pos"] = [float(100 + (i % 40) * 190), float(100 + int(i / 40.0) * 190)]
		objs.append(o)
	map["objects"] = objs
	var t0 := Time.get_ticks_usec()
	var view := _make_view(map)
	view.flush_updates()
	var build_ms := (Time.get_ticks_usec() - t0) / 1000.0
	eq(view.object_sound_walls().size(), 750, "only the 750 fireplaces have blockers")
	t0 = Time.get_ticks_usec()
	(objs[0] as Dictionary)["pos"] = [300.0, 300.0]
	view.update_item("object", "o0")      # a torch: no blocker -> sound segments untouched
	view.flush_updates()
	var torch_ms := (Time.get_ticks_usec() - t0) / 1000.0
	t0 = Time.get_ticks_usec()
	(objs[1] as Dictionary)["pos"] = [500.0, 300.0]
	view.update_item("object", "o1")      # a fireplace: its 3 segments are rebuilt
	view.flush_updates()
	var fp_ms := (Time.get_ticks_usec() - t0) / 1000.0
	t0 = Time.get_ticks_usec()
	view.call("_refresh_all_object_sound")
	var all_ms := (Time.get_ticks_usec() - t0) / 1000.0
	print("BENCH sound blockers: 1500 objects (750 fireplaces, 2250 segments) view build %.1f ms (blocker share %.2f ms); move torch %.2f ms; move fireplace %.2f ms" % [build_ms, all_ms, torch_ms, fp_ms])
	check(all_ms < 60.0, "all blockers of 1500 objects recomputed in %.2f ms" % all_ms)
	check(fp_ms < 50.0, "moving one fireplace stays cheap (%.2f ms)" % fp_ms)
	view.queue_free()
	MapAssets.unregister("sb-test-torch")
	await frames(1)
