extends Node
## Visual driver (wave 9, KEY layersedit): the map editor's outliner in several states.
##   LE_SIZE=max|min LE_OUT=/tmp/dmc-shots-w9-layersedit/en/ \
##   tools/shot.sh map_editor /tmp/dmc-shots-w9-layersedit/en/last.png 2 '{}' res://tests/layersedit_shot.gd
## Shots: <size>_1_outliner (sections open, focused sub-layer strip with opacity), <size>_2_search,
## <size>_3_groups (group row open, attachments), <size>_4_collapsed (all fixed layers folded), <size>_5_opacity_canvas.

var OUT := "/tmp/dmc-shots-w9-layersedit/en/"
var SIZE := "max"


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait_frames: int = 12) -> void:
	await frames(wait_frames)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + SIZE + "_" + name + ".png")
		print("LE shot ", name, " ", img.get_size())


func _find_editor(n: Node) -> MapEditorView:
	if n is MapEditorView:
		return n
	for c in n.get_children():
		var r := _find_editor(c)
		if r != null:
			return r
	return null


func run() -> void:
	if not OS.get_environment("LE_OUT").is_empty():
		OUT = OS.get_environment("LE_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	if not OS.get_environment("LE_SIZE").is_empty():
		SIZE = OS.get_environment("LE_SIZE")
	var win := get_window()
	if SIZE == "min":
		win.mode = Window.MODE_WINDOWED
		await frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await frames(10)
	await Library.wait_idle()
	MapTextures.synchronous = true
	var ed := _find_editor(get_tree().root)
	if ed == null:
		print("ERROR: editor view not found")
		return
	var demo: GDScript = load("res://map/demo/map_demo.gd")
	var doc: Dictionary = demo.call("build_doc")
	doc["environment"]["darkness"] = 0.2
	# content for the outliner: labels, a decoration sub-layer at 60 %, a named group, a mount with a rider + torch
	var lab := Model.text_label(I18n.t("Crypt"))
	lab["pos"] = [700.0, 500.0]
	var lab2 := Model.text_label(I18n.t("Altar"))
	lab2["pos"] = [2200.0, 500.0]
	doc["labels"].append_array([lab, lab2])
	(doc["layers"] as Array).insert(2, Model.sublayer("deco", I18n.t("Decoration"), "prop", {"opacity": 0.6}))
	var gid := Store.new_id()
	doc["groups"] = [{"id": gid, "name": I18n.t("Camp"), "visible": true, "locked": false, "collapsed": false}]
	for i in 3:
		var o := Model.map_object(str(demo.get_script_constant_map().get("CRATE_ID", "")))
		o["name"] = "%s %d" % [I18n.t("Barrel"), i + 1]
		o["layer"] = "deco"
		o["group"] = gid
		o["pos"] = [1700.0 + i * 120.0, 1400.0]
		doc["objects"].append(o)
	var horse := Model.token(I18n.t("Horse"))
	horse["kind"] = "npc"
	horse["frame"] = "mount"
	horse["size"] = 2.0
	horse["pos"] = [1500.0, 900.0]
	var rider: Dictionary = {}
	for t: Variant in doc["tokens"]:
		if t is Dictionary and str((t as Dictionary).get("kind", "")) == "pc":
			rider = t
			break
	doc["tokens"].append(horse)
	MapLevels.migrate(doc)
	if not rider.is_empty():
		rider["pos"] = [1500.0, 880.0]
		MapAttach.mount((doc["tokens"] as Array) + (doc["objects"] as Array), rider, horse)
	var item := Library.create_item("map", str(doc.get("name", "Demo")), {"doc": doc})
	ed.open_map(str(item["id"]))
	await frames(12)
	ed.show_dock_tab("layers")
	await frames(6)
	var o: MapOutliner = ed._layers.outline
	o.rebuild()
	for k in ["frame:prop", "frame:map", "frame:text", "frame:mount", "frame:character", "layer:deco", "layer:objects"]:
		o.set_collapsed(k, false)
	await frames(20)
	ed._layers.set_current("deco")
	o.focus_key("layer:deco")
	await frames(20)
	await snap("1_outliner")
	o.search.text = I18n.t("Barrel").to_lower()
	o.set_filter(o.search.text)
	await snap("2_search")
	o.search.text = ""
	o.set_filter("")
	o.set_collapsed("group:deco:" + gid, false)
	ed.select(ed._layers.group_entries(gid))
	o.focus_key("group:deco:" + gid)
	await frames(20)
	await snap("3_groups")
	for t in o.tree.get_root().get_children():
		o.set_collapsed(str((t.get_metadata(0) as Dictionary).get("key", "")), true)
	o.focus_key("frame:map")
	await frames(30)
	await snap("4_collapsed")
	ed.clear_selection()
	ed._layers.set_frame_opacity("map", 0.45)
	await frames(10)
	await snap("5_opacity_canvas")
