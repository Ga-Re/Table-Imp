extends Node
## Visual driver for the wave-7 map properties (KEY mapprops):
##   tools/shot.sh map_editor /tmp/dmc-shots-w7-mapprops/bg.png 40 '{"s": "bg"}' res://tests/mapprops_shot.gd
##   tools/shot.sh play /tmp/dmc-shots-w7-mapprops/play.png 40 '{"s": "play"}' res://tests/mapprops_shot.gd
## Scenarios ("s"): bg (Map tab: background + grid sections) | calib (two-click calibration in progress with live
## grid preview) | tv (TV + map sounds sections) | min (bg at the minimum window 1100 × 680) | play (Play view,
## Sound tab, "Map" group with the map sounds of the running scene).

const M := {}


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _find(n: Node, cls: String) -> Node:
	if n.get_script() != null and (n.get_script() as Script).get_global_name() == cls:
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null


## A procedural battle map: stone floor, 70 px cells, a few walls (20 × 14 cells).
func _map_picture() -> Dictionary:
	var w := 1400
	var h := 980
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color("#8a7b62"))
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in 600:
		var x := rng.randi_range(0, w - 20)
		var y := rng.randi_range(0, h - 20)
		img.fill_rect(Rect2i(x, y, rng.randi_range(6, 20), rng.randi_range(6, 20)), Color("#7d6f57") if i % 2 == 0 else Color("#968669"))
	for c in range(0, w, 70):
		img.fill_rect(Rect2i(c, 0, 2, h), Color("#3e3528"))
	for r in range(0, h, 70):
		img.fill_rect(Rect2i(0, r, w, 2), Color("#3e3528"))
	for wall: Rect2i in [Rect2i(0, 0, w, 35), Rect2i(0, 0, 35, h), Rect2i(w - 35, 0, 35, h), Rect2i(0, h - 35, w, 35), Rect2i(490, 0, 35, 420), Rect2i(490, 560, 35, 420), Rect2i(910, 350, 490, 35)]:
		img.fill_rect(wall, Color("#2a2520"))
	img.fill_rect(Rect2i(140, 140, 280, 140), Color("#5b3b22"))
	img.fill_rect(Rect2i(700, 630, 140, 210), Color("#5b3b22"))
	var path := App.ws("tavern_cellar_20x14.png")
	img.save_png(path)
	return Library.import_file(path, {"category": "map_image", "name": "Tavern cellar 20x14"})


func run() -> void:
	var a := OS.get_cmdline_user_args()
	var raw: Variant = JSON.parse_string(a[3]) if a.size() > 3 else {}
	var args: Dictionary = raw if raw is Dictionary else {}
	var scenario := str(args.get("s", "bg"))
	if scenario == "min":
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(UI.s(1100), UI.s(680))
		await _frames(8)
	await Library.wait_idle()
	var pic := _map_picture()
	# real (starter) sounds where available, so Play can load them; named placeholders otherwise
	var snd_ids: Array[String] = []
	for it in Library.query({"kind": "sound", "sort": "name"}):
		if snd_ids.size() < 3:
			snd_ids.append(str(it["id"]))
	for n: Array in [["Tavern crowd", "ambience"], ["Fireplace crackle", "ambience"], ["Floorboard creak", "sfx"]]:
		if snd_ids.size() < 3:
			snd_ids.append(str(Library.create_item("sound", str(n[0]), {"category": str(n[1])})["id"]))
	if scenario == "play":
		await _play(pic, snd_ids)
		return
	var ed: MapEditorView = _find(get_tree().root, "MapEditorView")
	if ed == null:
		print("ERROR: editor view not found")
		return
	var item := Library.create_item("map", "Tavern", {"doc": Model.map("Tavern", 3000, 2000)})
	ed.open_map(str(item["id"]))
	await _frames(6)
	ed.show_map_properties()
	await _frames(4)
	var p := ed.map_panel
	p.set_background(str(pic.get("id", "")))
	var sid := p.add_sound(snd_ids[0])
	p.add_sound(snd_ids[1])
	p.add_sound(snd_ids[2])
	p.set_sound(sid, "volume", 0.55)
	await _frames(4)
	ed.view.fit()
	await _frames(4)
	match scenario:
		"calib":
			ed.align_background()   # wave 11 (fiteditor, M11): "Align map …" replaced the grid calibration
			if ed.fit.question != null:
				ed.fit.confirm_question()
			p.reveal("background")
		"tv":
			for key: String in ["background", "grid"]:
				var f: VBoxContainer = p._sections[key]
				if (f.get_meta("collapsible") as Collapsible).is_expanded():
					(f.get_meta("header") as Button).pressed.emit()
			await _frames(30)
	ed.view.queue_redraw()
	await _frames(30)


func _play(pic: Dictionary, snd_ids: Array[String]) -> void:
	var doc := Model.map("Tavern", 1400, 980)
	doc["grid"]["px"] = 70.0
	var img := Model.map_image(str(pic.get("id", "")))
	img["background"] = true
	(doc["images"] as Array).append(img)
	var e1 := Model.map_sound_entry(snd_ids[0])
	var e2 := Model.map_sound_entry(snd_ids[1])
	e2["volume"] = 0.5
	var e3 := Model.map_sound_entry(snd_ids[2])
	e3["random"] = true
	doc["map_sounds"] = [e1, e2, e3]
	var item := Library.create_item("map", "Tavern", {"doc": doc})
	var c := Campaigns.create_campaign("Map sounds")
	var s := Campaigns.create_session(str(c["id"]), "Session 1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Tavern cellar")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(sc)
	await _frames(10)
	var dock := _find_dock(get_tree().root)
	if dock != null:
		dock.current_tab = 3
	await _frames(10)
	Play.audio.set_map_sound_muted(2, true)
	var panel: Node = _find(get_tree().root, "PlaySoundPanel")
	if panel != null:
		await _frames(10)
		for ch in panel.get_children():
			if ch is ScrollContainer:
				(ch as ScrollContainer).ensure_control_visible(panel.get("_map_list"))
	await _frames(40)


func _find_dock(n: Node) -> TabContainer:
	if n is TabContainer and n.get_node_or_null("sound") != null:
		return n
	for ch in n.get_children():
		var r := _find_dock(ch)
		if r != null:
			return r
	return null
