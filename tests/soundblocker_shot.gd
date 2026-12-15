extends Node
## Visual driver: sound blockers of placed composites in the map editor.
##   tools/shot.sh map_editor /tmp/dmc-shots-w5-soundblocker/map.png 40 '{}' res://tests/soundblocker_shot.gd
## Two fireplaces (one rotated 90°) and a map sound; the GM gizmo draws the blockers as dashed
## purple lines. Prints the gain of the fire for a listener in front of / behind the hearth.

func _find_editor(n: Node) -> MapEditorView:
	if n is MapEditorView:
		return n
	for c in n.get_children():
		var r := _find_editor(c)
		if r != null:
			return r
	return null


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	var ed := _find_editor(get_tree().root)
	if ed == null:
		print("ERROR: editor view not found")
		return
	if OS.get_environment("SB_MIN") == "1":
		get_window().size = Vector2i((Vector2(1100, 680) * UI.scale).round())
		await _frames(6)
	MapAssets.register_composite("sb-shot-fireplace", AssetDoc.build_template("fireplace"))
	var item := Library.create_item("map", "Hall", {"doc": Model.map("Hall", 1400, 900)})
	ed.open_map(str(item["id"]))
	await _frames(8)
	var a := Model.map_object("sb-shot-fireplace")
	a["pos"] = [500.0, 450.0]
	var b := Model.map_object("sb-shot-fireplace")
	b["pos"] = [1000.0, 450.0]
	b["rotation"] = 90.0
	var s := Model.sound()
	s["pos"] = [500.0, 150.0]
	s["radius"] = 4.0
	ed.add_items("sb", [{"kind": "object", "item": a}, {"kind": "object", "item": b}, {"kind": "sound", "item": s}], false)
	ed.clear_selection()
	ed.view.flush_updates()
	ed.view.fit_rect(Rect2(150, 100, 1100, 700), false)
	var segs := ed.view.wall_segments("sound")
	var o := ed.view.get_item_node("object", str(a["id"])) as MapObject
	if o != null and o.composite != null and not o.composite.sounds.is_empty():
		var snd: MapSound = o.composite.sounds[0]
		for p: Vector2 in [Vector2(500, 650), Vector2(500, 250)]:
			var g := MapSound.gain_for(snd.data, snd.global_position, snd.get_radius_px(), PackedVector2Array([p]), segs)
			print("SB listener %s: gain %.2f muffled %s" % [str(p), float(g["gain"]), str(g["muffled"])])
	print("SB object sound walls: %d, sound segments: %d" % [ed.view.object_sound_walls().size(), segs.size()])
	App.set_continuous("soundblocker_shot", true)
	await _frames(6)
